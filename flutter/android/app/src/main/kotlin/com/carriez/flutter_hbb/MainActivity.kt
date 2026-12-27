package com.carriez.flutter_hbb

/**
 * Handle events from flutter
 *
 * Inspired by [droidVNC-NG] https://github.com/bk138/droidVNC-NG
 */

import ffi.FFI

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.ClipboardManager
import android.os.Bundle
import android.os.Build
import android.util.Log
import android.view.KeyEvent
import android.view.InputDevice
import android.view.MotionEvent
import android.view.WindowManager
import android.media.MediaCodecInfo
import android.media.MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface
import android.media.MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420SemiPlanar
import android.media.MediaCodecList
import android.media.MediaFormat
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import android.util.DisplayMetrics
import androidx.annotation.RequiresApi
import org.json.JSONArray
import org.json.JSONObject
import com.hjq.permissions.XXPermissions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream


class MainActivity : FlutterActivity() {
    companion object {
        var flutterMethodChannel: MethodChannel? = null
        private var _rdClipboardManager: RdClipboardManager? = null
        val rdClipboardManager: RdClipboardManager?
            get() = _rdClipboardManager;
    }

    private val channelTag = "mChannel"
    private val reqTouchpadDiagnostic = 0x6D41
    private val logTag = "mMainActivity"
    private sealed class PendingPicker {
        data class ImportFiles(val result: MethodChannel.Result) : PendingPicker()
        data class ExportFile(val source: File, val result: MethodChannel.Result) : PendingPicker()
        data class ExportTouchpadTrace(val report: String, val result: MethodChannel.Result) : PendingPicker()
        data class ImportDirectory(val result: MethodChannel.Result) : PendingPicker()
        data class ExportFiles(
            val sources: List<File>,
            val rejected: Int,
            val result: MethodChannel.Result,
            val documentLogs: Boolean = false
        ) : PendingPicker()
    }

    private data class ExportSource(
        val file: File,
        val children: List<ExportSource>?
    )

    private var pendingPicker: PendingPicker? = null
    private val documentPicker by lazy { DocumentPicker(this) }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterMethodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            channelTag
        )
        initFlutterChannel(flutterMethodChannel!!)
        initTouchpadDiagnosticsChannel(flutterEngine)
        initDesktopGesturesChannel(flutterEngine)
        thread {
            try {
                setCodecInfo()
            } catch (e: Exception) {
                Log.e("MainActivity", "Failed to setCodecInfo: ${e.message}", e)
            }
        }
    }

    private var nativeCtrlKeys = 0
    private var lastNativeCtrl = false
    private var desktopGesturesChannel: MethodChannel? = null
    private val keyboardCaptureGate = DesktopKeyboardCaptureGate()
    private var keyboardCaptureActive = false
    private val desktopInputSession = DesktopInputSessionState()
    private var desktopResumed = false
    private var lastDesktopInputState: Map<String, Any>? = null
    // Aggregate event counts only. No key names, text, scan codes or coordinates.
    private var desktopScrollCount = 0L
    private var desktopPinchCount = 0L
    private var desktopMetaCount = 0L
    private var desktopAltCount = 0L

    // A public Android 36.1 API, resolved by name to retain the current 36.0
    // compile SDK and older-device compatibility. No hidden Samsung API.
    private val keyboardCaptureMethod by lazy {
        if (Build.VERSION.SDK_INT < 36 ||
            checkSelfPermission("android.permission.CAPTURE_KEYBOARD") !=
                android.content.pm.PackageManager.PERMISSION_GRANTED) {
            null
        } else {
            try {
                WindowManager.LayoutParams::class.java.getMethod(
                    "setKeyboardCaptureEnabled", java.lang.Boolean.TYPE)
            } catch (_: ReflectiveOperationException) {
                null
            } catch (_: SecurityException) {
                null
            }
        }
    }

    private fun updateKeyboardCapture(): Boolean {
        val method = keyboardCaptureMethod
        val wanted = keyboardCaptureGate.shouldCapture(method != null)
        if (wanted == keyboardCaptureActive) return keyboardCaptureActive
        if (method == null) return false
        try {
            val attributes = window.attributes
            method.invoke(attributes, wanted)
            window.attributes = attributes
            keyboardCaptureActive = wanted
        } catch (error: Exception) {
            // Never log key events or typed content.
            Log.w(logTag, "Focused-window keyboard capture unavailable", error)
            if (wanted) {
                keyboardCaptureGate.setRequested(false)
            }
        }
        return keyboardCaptureActive
    }

    private fun desktopInputSnapshot(accepted: Boolean = true): Map<String, Any> = mapOf(
        "accepted" to accepted,
        "generation" to desktopInputSession.generation(),
        "revision" to desktopInputSession.revision(),
        "open" to desktopInputSession.isOpen(),
        "resumed" to desktopResumed,
        "window_focus" to hasWindowFocus(),
        "view_focus" to (findViewById<FlutterView>(FlutterActivity.FLUTTER_VIEW_ID)?.hasFocus() == true),
        "gestures_requested" to desktopInputSession.gesturesRequested(),
        "gestures_active" to (touchpadPinches?.enabled == true),
        "capture_supported" to (keyboardCaptureMethod != null),
        "capture_requested" to desktopInputSession.captureRequested(),
        "capture_active" to keyboardCaptureActive,
        "ctrl" to lastNativeCtrl,
        "scroll_count" to desktopScrollCount,
        "pinch_count" to desktopPinchCount,
        "meta_count" to desktopMetaCount,
        "alt_count" to desktopAltCount
    )

    private fun applyDesktopInputState(): Map<String, Any> {
        val foreground = desktopResumed && hasWindowFocus()
        val gestures = foreground && desktopInputSession.gesturesRequested()
        touchpadPinches?.let {
            if (it.enabled != gestures) it.setActive(gestures)
        }
        if (foreground && desktopInputSession.focusRequested() && currentFocus == null) {
            // Flutter confirms its remote canvas owns focus before asking the
            // native view to recover. Never override another native view.
            findViewById<FlutterView>(FlutterActivity.FLUTTER_VIEW_ID)?.requestFocus()
        }
        keyboardCaptureGate.setResumed(desktopResumed)
        keyboardCaptureGate.setFocused(hasWindowFocus())
        keyboardCaptureGate.setRequested(desktopInputSession.captureRequested())
        updateKeyboardCapture()
        val state = desktopInputSnapshot()
        if (state != lastDesktopInputState) {
            lastDesktopInputState = state
            if (desktopInputSession.isOpen()) {
                desktopGesturesChannel?.invokeMethod("input_state", state)
            }
        }
        return state
    }

    private fun resetNativeDesktopInput() {
        touchpadPinches?.resetForSession()
        touchpadDragOrigins.values.forEach { it.recycle() }
        touchpadDragOrigins.clear()
        touchpadContacts.clear()
        nativeCtrlKeys = 0
        lastNativeCtrl = false
        desktopScrollCount = 0
        desktopPinchCount = 0
        desktopMetaCount = 0
        desktopAltCount = 0
        lastDesktopInputState = null
    }

    override fun onResume() {
        super.onResume()
        desktopResumed = true
        applyDesktopInputState()
    }

    override fun onPause() {
        desktopResumed = false
        nativeCtrlKeys = 0
        publishNativeCtrl(false)
        applyDesktopInputState()
        super.onPause()
    }

    private fun publishNativeCtrl(pressed: Boolean) {
        if (lastNativeCtrl != pressed) {
            lastNativeCtrl = pressed
            if (desktopInputSession.isOpen()) {
                desktopGesturesChannel?.invokeMethod("ctrl_state", mapOf(
                    "generation" to desktopInputSession.generation(), "pressed" to pressed))
            }
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        // Aggregate only the two categories relevant to system capture.
        if (desktopInputSession.isOpen() && hasWindowFocus() &&
            event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
            when (event.keyCode) {
                KeyEvent.KEYCODE_META_LEFT, KeyEvent.KEYCODE_META_RIGHT -> desktopMetaCount++
                KeyEvent.KEYCODE_ALT_LEFT, KeyEvent.KEYCODE_ALT_RIGHT -> desktopAltCount++
            }
        }
        // Only retain the two modifier bits, never characters or other keys.
        val bit = when (event.keyCode) {
            KeyEvent.KEYCODE_CTRL_LEFT -> 1
            KeyEvent.KEYCODE_CTRL_RIGHT -> 2
            else -> 0
        }
        if (bit != 0) {
            if (event.action == KeyEvent.ACTION_DOWN) nativeCtrlKeys = nativeCtrlKeys or bit
            if (event.action == KeyEvent.ACTION_UP) nativeCtrlKeys = nativeCtrlKeys and bit.inv()
            publishNativeCtrl(nativeCtrlKeys != 0)
        }
        if (event.action == KeyEvent.ACTION_DOWN &&
            KeyEvent.isModifierKey(event.keyCode) && currentFocus == null) {
            // Android can drop modifier-first input when the native view has no focus.
            findViewById<FlutterView>(FlutterActivity.FLUTTER_VIEW_ID)?.requestFocus()
        }
        return super.dispatchKeyEvent(event)
    }

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
        if (desktopInputSession.isOpen() && event.actionMasked == MotionEvent.ACTION_SCROLL) {
            desktopScrollCount++
            publishNativeCtrl(nativeCtrlKeys != 0 || nativeControlPressed(event))
        }
        val hover = normalizeTouchpadHover(event)
        TouchpadDiagnostics.record(event, "generic") { if (hover == null) "ORIGINAL" else "NORMALIZED_HOVER" }
        if (isVirtualMouseFinger(event) && Log.isLoggable("RustDeskTouchpad", Log.DEBUG)) {
            Log.d("RustDeskTouchpad", "genericAction=${event.actionMasked} gesture=${touchpadGesture(event)} buttons=${event.buttonState} normalized=${hover != null}")
        }
        if (hover == null) return super.dispatchGenericMotionEvent(event)
        return try {
            super.dispatchGenericMotionEvent(hover)
        } finally {
            hover.recycle()
        }
    }

    private var touchpadPinches: TouchpadPinchDispatcher? = null
    private val touchpadContacts = mutableMapOf<Int, TouchpadContactRouter>()
    // Transient origin for an actual single contact. Never written to the diagnostic trace.
    private val touchpadDragOrigins = mutableMapOf<Int, MotionEvent>()

    private fun clearTouchpadDragOrigin(deviceId: Int) {
        touchpadDragOrigins.remove(deviceId)?.recycle()
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        if (event.source == InputDevice.SOURCE_MOUSE && event.buttonState == 0 &&
            event.device?.supportsSource(InputDevice.SOURCE_TOUCHPAD) == true) {
            publishNativeCtrl(nativeCtrlKeys != 0 || nativeControlPressed(event))
        }
        if (touchpadPinches?.handle(event, hasWindowFocus()) {
                val ending = touchpadContacts.remove(event.deviceId)
                    ?.route(TouchpadContactRouter.Action.CANCEL,
                        TouchpadContactRouter.Gesture.SINGLE, false)
                    ?.filter { it != TouchpadContactRouter.Route.ORIGINAL }.orEmpty()
                if (ending.isNotEmpty()) dispatchTouchpadRoutes(event, ending)
                clearTouchpadDragOrigin(event.deviceId)
            } == true) {
            TouchpadDiagnostics.record(event, "touch") {
                "${touchpadPinches?.lastRoute ?: "PINCH"} ctrl=${nativeControlPressed(event)} focus=${hasWindowFocus()}"
            }
            return true
        }
        if (!isTouchpadContact(event)) {
            // A pinch may add a pointer before the single-pointer router sees its new
            // classification. Terminate any synthetic primary press first.
            val interrupted = if (event.source == InputDevice.SOURCE_MOUSE && event.pointerCount > 1) {
                val routes = touchpadContacts[event.deviceId]?.interruptForMultitouch().orEmpty()
                clearTouchpadDragOrigin(event.deviceId)
                if (routes.isNotEmpty()) dispatchTouchpadRoutes(event, routes)
                routes
            } else emptyList()
            TouchpadDiagnostics.record(event, "touch") {
                if (interrupted.isEmpty()) "ORIGINAL_UNMATCHED" else
                    interrupted.joinToString(",") + ",ORIGINAL_UNMATCHED"
            }
            if (isVirtualMouseFinger(event) && Log.isLoggable("RustDeskTouchpad", Log.DEBUG)) {
                Log.d("RustDeskTouchpad", "unmatchedContact action=${event.actionMasked} gesture=${touchpadGesture(event)} buttons=${event.buttonState}")
            }
            return super.dispatchTouchEvent(event)
        }
        val action = touchpadContactAction(event)
        if (action == null) {
            TouchpadDiagnostics.record(event, "touch") { "ORIGINAL_ACTION" }
            return super.dispatchTouchEvent(event)
        }
        val router = touchpadContacts.getOrPut(event.deviceId) {
            // Older Android versions cannot reliably classify two-finger swipes.
            TouchpadContactRouter(Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
        }
        val gesture = touchpadGesture(event)
        val routes = router.route(action, gesture, event.buttonState != 0)
        if (action == TouchpadContactRouter.Action.DOWN) {
            clearTouchpadDragOrigin(event.deviceId)
            if (router.isAwaitingDrag()) {
                touchpadDragOrigins[event.deviceId] = touchpadMouseEvent(
                    event, MotionEvent.ACTION_DOWN, MotionEvent.BUTTON_PRIMARY)
            }
        }
        TouchpadDiagnostics.record(event, "touch") {
            "gesture=$gesture routes=" + (if (routes.isEmpty()) "NONE" else routes.joinToString(",")) +
                " ctrl=${nativeControlPressed(event)} focus=${hasWindowFocus()}"
        }
        if (action == TouchpadContactRouter.Action.UP ||
            action == TouchpadContactRouter.Action.CANCEL) {
            touchpadContacts.remove(event.deviceId)
        }

        // Opt-in via adb log tag. Never log coordinates, keystrokes or session data.
        if (Log.isLoggable("RustDeskTouchpad", Log.DEBUG)) {
            Log.d("RustDeskTouchpad", "action=$action gesture=$gesture buttons=${event.buttonState} routes=$routes")
        }

        return try {
            dispatchTouchpadRoutes(event, routes)
        } finally {
            if (!router.isAwaitingDrag()) clearTouchpadDragOrigin(event.deviceId)
        }
    }

    private fun dispatchTouchpadRoutes(
        event: MotionEvent, routes: List<TouchpadContactRouter.Route>
    ): Boolean {
        var handled = routes.isEmpty()
        for (route in routes) {
            if (route == TouchpadContactRouter.Route.ORIGINAL) {
                handled = super.dispatchTouchEvent(event) || handled
                continue
            }
            val mouseAction = when (route) {
                TouchpadContactRouter.Route.HOVER -> MotionEvent.ACTION_HOVER_MOVE
                TouchpadContactRouter.Route.MOUSE_DOWN,
                TouchpadContactRouter.Route.PAN_DOWN,
                TouchpadContactRouter.Route.DRAG_DOWN -> MotionEvent.ACTION_DOWN
                TouchpadContactRouter.Route.MOUSE_MOVE,
                TouchpadContactRouter.Route.PAN_MOVE,
                TouchpadContactRouter.Route.DRAG_MOVE -> MotionEvent.ACTION_MOVE
                TouchpadContactRouter.Route.MOUSE_UP,
                TouchpadContactRouter.Route.PAN_UP,
                TouchpadContactRouter.Route.DRAG_UP -> MotionEvent.ACTION_UP
                TouchpadContactRouter.Route.MOUSE_CANCEL,
                TouchpadContactRouter.Route.PAN_CANCEL,
                TouchpadContactRouter.Route.DRAG_CANCEL -> MotionEvent.ACTION_CANCEL
                TouchpadContactRouter.Route.ORIGINAL -> continue
            }
            val buttons = when (route) {
                TouchpadContactRouter.Route.MOUSE_DOWN,
                TouchpadContactRouter.Route.MOUSE_MOVE -> event.buttonState
                TouchpadContactRouter.Route.DRAG_DOWN,
                TouchpadContactRouter.Route.DRAG_MOVE -> MotionEvent.BUTTON_PRIMARY
                else -> 0
            }
            val mouseEvent =
                if (route == TouchpadContactRouter.Route.DRAG_DOWN) {
                    touchpadDragOrigins.remove(event.deviceId)
                        ?: touchpadMouseEvent(event, mouseAction, buttons)
                } else {
                    touchpadMouseEvent(event, mouseAction, buttons)
                }
            try {
                if (route == TouchpadContactRouter.Route.HOVER) {
                    super.dispatchGenericMotionEvent(mouseEvent)
                } else {
                    super.dispatchTouchEvent(mouseEvent)
                }
                // Keep receiving the rest of the physical contact, even when Flutter
                // has no hover listener for the current widget.
                handled = true
            } finally {
                mouseEvent.recycle()
            }
        }
        return handled
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == reqTouchpadDiagnostic) {
            val pending = pendingPicker as? PendingPicker.ExportTouchpadTrace ?: return
            pendingPicker = null
            val destination = data?.data
            if (resultCode != Activity.RESULT_OK || destination == null) {
                pending.result.success(false)
                return
            }
            thread {
                try {
                    contentResolver.openOutputStream(destination, "wt")?.use { output ->
                        output.write(pending.report.toByteArray(Charsets.UTF_8))
                    } ?: throw IllegalStateException("Unable to write the diagnostic report")
                    runOnUiThread { pending.result.success(true) }
                } catch (e: Exception) {
                    runOnUiThread { pending.result.error("export_failed", "Unable to write the report", null) }
                }
            }
            return
        }
        if (documentPicker.onResult(requestCode, resultCode, data)) return
        if (requestCode == REQ_IMPORT_FILES) {
            val pending = pendingPicker as? PendingPicker.ImportFiles ?: return
            pendingPicker = null
            if (resultCode != Activity.RESULT_OK || data == null) {
                pending.result.success(emptyList<Map<String, String>>())
                return
            }

            val uris = linkedSetOf<Uri>()
            data.data?.let { uris.add(it) }
            data.clipData?.let { clipData ->
                for (index in 0 until clipData.itemCount) {
                    uris.add(clipData.getItemAt(index).uri)
                }
            }
            thread {
                val files = uris.map { uri ->
                    mapOf(
                        "uri" to uri.toString(),
                        "name" to (displayName(uri) ?: uri.lastPathSegment.orEmpty())
                    )
                }
                runOnUiThread { pending.result.success(files) }
            }
            return
        }
        if (requestCode == REQ_EXPORT_FILE) {
            val pending = pendingPicker as? PendingPicker.ExportFile ?: return
            pendingPicker = null
            val destination = data?.data

            if (resultCode != Activity.RESULT_OK || destination == null) {
                pending.result.success(false)
                return
            }

            thread {
                try {
                    FileInputStream(pending.source).use { input ->
                        contentResolver.openOutputStream(destination, "wt")?.use { output ->
                            input.copyTo(output)
                        } ?: throw IllegalStateException("Unable to open the selected destination")
                    }
                    runOnUiThread { pending.result.success(true) }
                } catch (e: Exception) {
                    Log.e(logTag, "Failed to export file", e)
                    runOnUiThread {
                        pending.result.error("export_failed", e.message, null)
                    }
                }
            }
            return
        }
        if (requestCode == REQ_IMPORT_DIRECTORY) {
            val pending = pendingPicker as? PendingPicker.ImportDirectory ?: return
            pendingPicker = null
            val treeUri = data?.data
            if (resultCode != Activity.RESULT_OK || treeUri == null) {
                pending.result.success(null)
                return
            }
            thread {
                val selected = mapOf(
                    "uri" to treeUri.toString(),
                    "name" to (treeDisplayName(treeUri) ?: "Imported")
                )
                runOnUiThread { pending.result.success(selected) }
            }
            return
        }
        if (requestCode == REQ_EXPORT_FILES) {
            val pending = pendingPicker as? PendingPicker.ExportFiles ?: return
            pendingPicker = null
            val treeUri = data?.data
            if (resultCode != Activity.RESULT_OK || treeUri == null) {
                pending.result.success(null)
                return
            }
            thread {
                var exported = 0
                var failed = pending.rejected
                var processed = 0
                try {
                    val sources = pending.sources.map { snapshotExportSource(it) }
                    val rootDocId = DocumentsContract.getTreeDocumentId(treeUri)
                    sources.forEach { source ->
                        val ok = source?.let {
                            copyExportSourceToTree(treeUri, rootDocId, it)
                        } ?: false
                        if (ok) exported++ else failed++
                        processed++
                    }
                } catch (e: Exception) {
                    Log.e(logTag, "Failed to export selected files", e)
                    failed += pending.sources.size - processed
                }
                if (pending.documentLogs) {
                    try {
                        exported += (application as MainApplication).documentStorage.logs.exportTo(treeUri)
                    } catch (error: Exception) {
                        Log.e(logTag, "Failed to export document logs", error)
                        failed++
                    }
                }
                runOnUiThread {
                    pending.result.success(mapOf("exported" to exported, "failed" to failed))
                }
            }
            return
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (_rdClipboardManager == null) {
            _rdClipboardManager = RdClipboardManager(getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager)
            FFI.setClipboardManager(_rdClipboardManager!!)
        }
    }

    private fun initDesktopGesturesChannel(flutterEngine: FlutterEngine) {
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DESKTOP_GESTURES_CHANNEL)
        desktopGesturesChannel = channel
        val dispatcher = TouchpadPinchDispatcher(
            viewOrigin = {
                IntArray(2).also { position ->
                    findViewById<FlutterView>(FlutterActivity.FLUTTER_VIEW_ID)
                        ?.getLocationOnScreen(position)
                }
            },
            emit = { phase, args ->
                if (desktopInputSession.isOpen()) {
                    if (phase == "begin") desktopPinchCount++
                    channel.invokeMethod("pinch_$phase", args +
                        ("generation" to desktopInputSession.generation()))
                }
            }
        )
        touchpadPinches = dispatcher
        channel.setMethodCallHandler { call, result ->
            val owner = ((call.arguments as? Map<*, *>)?.get("generation") as? Number)
                ?.toLong() ?: 0L
            when (call.method) {
                "begin_input_session" -> {
                    val previous = desktopInputSession.generation()
                    if (!desktopInputSession.begin(owner)) {
                        result.success(desktopInputSnapshot(false))
                    } else {
                        if (previous != owner) resetNativeDesktopInput()
                        result.success(applyDesktopInputState())
                    }
                }
                "configure_input_session" -> {
                    val revision = call.argument<Number>("revision")?.toLong() ?: 0L
                    if (desktopInputSession.configure(owner, revision,
                            call.argument<Boolean>("gestures") == true,
                            call.argument<Boolean>("capture") == true,
                            call.argument<Boolean>("focus") == true)) {
                        result.success(applyDesktopInputState())
                    } else {
                        result.success(desktopInputSnapshot(false))
                    }
                }
                "end_input_session" -> {
                    if (desktopInputSession.end(owner)) {
                        applyDesktopInputState()
                        resetNativeDesktopInput()
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                }
                "input_snapshot" -> result.success(desktopInputSnapshot(
                    desktopInputSession.isOpen() && desktopInputSession.generation() == owner))
                else -> result.notImplemented()
            }
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus) {
            nativeCtrlKeys = 0
            publishNativeCtrl(false)
        }
        applyDesktopInputState()
    }

    override fun onDestroy() {
        desktopInputSession.end(desktopInputSession.generation())
        desktopResumed = false
        applyDesktopInputState()
        touchpadPinches?.setActive(false)
        touchpadPinches = null
        desktopGesturesChannel = null
        touchpadDragOrigins.values.forEach { it.recycle() }
        touchpadDragOrigins.clear()
        touchpadContacts.clear()
        (pendingPicker as? PendingPicker.ExportTouchpadTrace)?.let {
            pendingPicker = null
            it.result.error("picker_closed", "Diagnostic export was interrupted", null)
        }
        if (isFinishing) TouchpadDiagnostics.clear()
        documentPicker.close()
        Log.e(logTag, "onDestroy")
        // Close outgoing connections when the user actually exits, not on configuration changes.
        if (isFinishing) {
            FFI.closeAllSessions()
        }
        super.onDestroy()
    }

    private fun initTouchpadDiagnosticsChannel(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, TouchpadDiagnostics.CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "snapshot" -> result.success(TouchpadDiagnostics.snapshot())
                    "start" -> result.success(TouchpadDiagnostics.start())
                    "stop" -> result.success(TouchpadDiagnostics.stop())
                    "clear" -> result.success(TouchpadDiagnostics.clear())
                    "report" -> {
                        if (TouchpadDiagnostics.isRecording()) {
                            result.error("recording", "Stop the recording before exporting", null)
                        } else {
                            result.success(TouchpadDiagnostics.report())
                        }
                    }
                    "save" -> {
                        if (TouchpadDiagnostics.isRecording()) {
                            result.error("recording", "Stop the recording before exporting", null)
                        } else if (pendingPicker != null) {
                            result.error("picker_in_progress", "Another document picker is open", null)
                        } else {
                            pendingPicker = PendingPicker.ExportTouchpadTrace(TouchpadDiagnostics.report(), result)
                            try {
                                startActivityForResult(
                                    Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                        addCategory(Intent.CATEGORY_OPENABLE)
                                        type = "text/plain"
                                        putExtra(Intent.EXTRA_TITLE, "rustdesk-touchpad-trace.txt")
                                    },
                                    reqTouchpadDiagnostic
                                )
                            } catch (e: Exception) {
                                pendingPicker = null
                                result.error("picker_unavailable", "Unable to open the save dialog", null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun initFlutterChannel(flutterMethodChannel: MethodChannel) {
        flutterMethodChannel.setMethodCallHandler { call, result ->
            if (documentPicker.handle(call, result)) return@setMethodCallHandler
            // make sure result will be invoked, otherwise flutter will await forever
            when (call.method) {
                // The controller-only build has no host services.
                "init_service", "start_capture", "stop_service" -> result.success(false)
                "check_permission" -> {
                    if (call.arguments is String) {
                        result.success(XXPermissions.isGranted(context, call.arguments as String))
                    } else {
                        result.success(false)
                    }
                }
                "request_permission" -> {
                    val permission = call.arguments as? String
                    // Controller-only: only request permissions used by outgoing features.
                    if (permission != null && (permission == android.Manifest.permission.POST_NOTIFICATIONS ||
                        permission == android.Manifest.permission.CAMERA)) {
                        requestPermission(context, permission)
                        result.success(true)
                    } else {
                        if (permission != null) {
                            flutterMethodChannel.invokeMethod("on_android_permission_result",
                                mapOf("type" to permission, "result" to false))
                        }
                        result.success(false)
                    }
                }
                START_ACTION -> {
                    if (call.arguments == android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS) {
                        startAction(context, android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                }
                "check_video_permission" -> result.success(false)
                "check_service" -> {
                    flutterMethodChannel.invokeMethod("on_state_changed", mapOf("name" to "input", "value" to "false"))
                    flutterMethodChannel.invokeMethod("on_state_changed", mapOf("name" to "media", "value" to "false"))
                    result.success(true)
                }
                "stop_input", "cancel_notification" -> result.success(true)
                "enable_soft_keyboard" -> {
                    // https://blog.csdn.net/hanye2020/article/details/105553780
                    if (call.arguments as Boolean) {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_ALT_FOCUSABLE_IM)
                    } else {
                        window.addFlags(WindowManager.LayoutParams.FLAG_ALT_FOCUSABLE_IM)
                    }
                    result.success(true)

                }
                "get_scroll_factor" -> {
                    // What Flutter's AndroidTouchProcessor multiplies AXIS_VSCROLL by, in dp,
                    // which stays the same when the density changes under the running activity.
                    result.success(
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            android.view.ViewConfiguration.get(this).scaledVerticalScrollFactor.toDouble() /
                                resources.displayMetrics.density
                        } else {
                            null
                        }
                    )
                }
                "try_sync_clipboard" -> {
                    rdClipboardManager?.syncClipboard(true)
                    result.success(true)
                }
                GET_START_ON_BOOT_OPT, SET_START_ON_BOOT_OPT -> result.success(false)
                SYNC_APP_DIR_CONFIG_PATH -> {
                    if (call.arguments is String) {
                        val prefs = getSharedPreferences(KEY_SHARED_PREFERENCES, MODE_PRIVATE)
                        val edit = prefs.edit()
                        edit.putString(KEY_APP_DIR_CONFIG_PATH, call.arguments as String)
                        edit.apply()
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                }
                PICK_IMPORT_FILES -> {
                    if (pendingPicker != null) {
                        result.error("picker_in_progress", "Another document picker is already open", null)
                    } else {
                        pendingPicker = PendingPicker.ImportFiles(result)
                        try {
                            startActivityForResult(
                                Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                    addCategory(Intent.CATEGORY_OPENABLE)
                                    type = "*/*"
                                    putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                                },
                                REQ_IMPORT_FILES
                            )
                        } catch (e: Exception) {
                            pendingPicker = null
                            result.error("picker_unavailable", e.message, null)
                        }
                    }
                }
                IMPORT_FILE -> {
                    val arguments = call.arguments as? Map<*, *>
                    val uri = (arguments?.get("uri") as? String)?.let {
                        runCatching { Uri.parse(it) }.getOrNull()
                    }
                    val path = arguments?.get("path") as? String
                    val overwrite = arguments?.get("overwrite") as? Boolean ?: false
                    val destination = path?.let { canonicalAppScopedFile(it) }

                    if (uri?.scheme != "content") {
                        result.error("invalid_uri", "The selected document URI is invalid", null)
                    } else if (destination == null ||
                        destination.isDirectory ||
                        destination.parentFile?.isDirectory != true) {
                        result.error("invalid_destination", "The destination is outside app-scoped storage", null)
                    } else {
                        thread {
                            var temporary: File? = null
                            var reservedDestination = false
                            var errorCode = "import_failed"
                            try {
                                val temporaryFile = File.createTempFile(
                                    ".rustdesk-import-",
                                    ".tmp",
                                    destination.parentFile
                                )
                                temporary = temporaryFile
                                contentResolver.openInputStream(uri)?.use { input ->
                                    FileOutputStream(temporaryFile).use { output ->
                                        input.copyTo(output)
                                    }
                                } ?: throw IllegalStateException("Unable to open the selected document")
                                if (!overwrite) {
                                    reservedDestination = destination.createNewFile()
                                    if (!reservedDestination) {
                                        throw IllegalStateException("The destination already exists")
                                    }
                                }
                                if (!temporaryFile.renameTo(destination)) {
                                    if (reservedDestination) {
                                        destination.delete()
                                    }
                                    errorCode = "rename_failed"
                                    throw IllegalStateException("Unable to replace the destination")
                                }
                                runOnUiThread { result.success(true) }
                            } catch (e: Exception) {
                                Log.e(logTag, "Failed to import file", e)
                                runOnUiThread {
                                    result.error(errorCode, e.message, null)
                                }
                            } finally {
                                temporary?.delete()
                            }
                        }
                    }
                }
                EXPORT_FILE -> {
                    val path = (call.arguments as? Map<*, *>)?.get("path") as? String
                    val source = path?.let { canonicalExportSource(it) }

                    if (source?.isFile != true) {
                        result.error("invalid_source", "The file is outside app-scoped storage", null)
                    } else if (pendingPicker != null) {
                        result.error("picker_in_progress", "Another document picker is already open", null)
                    } else {
                        val mimeType = MimeTypeMap.getSingleton()
                            .getMimeTypeFromExtension(source.extension.lowercase())
                            ?: "application/octet-stream"
                        pendingPicker = PendingPicker.ExportFile(source, result)
                        try {
                            startActivityForResult(
                                Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                    addCategory(Intent.CATEGORY_OPENABLE)
                                    type = mimeType
                                    putExtra(Intent.EXTRA_TITLE, source.name)
                                },
                                REQ_EXPORT_FILE
                            )
                        } catch (e: Exception) {
                            pendingPicker = null
                            result.error("picker_unavailable", e.message, null)
                        }
                    }
                }
                PICK_IMPORT_DIRECTORY -> {
                    if (pendingPicker != null) {
                        result.error("picker_in_progress", "Another document picker is already open", null)
                    } else {
                        pendingPicker = PendingPicker.ImportDirectory(result)
                        try {
                            startActivityForResult(
                                Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                                    putExtra(Intent.EXTRA_TITLE, "Select the folder to import")
                                },
                                REQ_IMPORT_DIRECTORY
                            )
                        } catch (e: Exception) {
                            pendingPicker = null
                            result.error("picker_unavailable", e.message, null)
                        }
                    }
                }
                IMPORT_DIRECTORY -> {
                    val arguments = call.arguments as? Map<*, *>
                    val uri = (arguments?.get("uri") as? String)?.let {
                        runCatching { Uri.parse(it) }.getOrNull()
                    }
                    val path = arguments?.get("path") as? String
                    val overwrite = arguments?.get("overwrite") as? Boolean ?: false
                    val destination = path?.let { canonicalAppScopedFile(it) }

                    if (uri?.scheme != "content") {
                        result.error("invalid_uri", "The selected document URI is invalid", null)
                    } else if (destination == null ||
                        destination.parentFile?.isDirectory != true ||
                        (destination.exists() && !destination.isDirectory)) {
                        result.error("invalid_destination", "The destination is outside app-scoped storage", null)
                    } else {
                        thread {
                            var temporary: File? = null
                            var backup: File? = null
                            val ok = try {
                                val parent = destination.parentFile
                                    ?: throw IllegalStateException("The destination has no parent")
                                temporary = File.createTempFile(
                                    ".rustdesk-import-dir-",
                                    ".tmp",
                                    parent
                                ).also {
                                    if (!it.delete() || !it.mkdir()) {
                                        throw IllegalStateException("Unable to create a temporary folder")
                                    }
                                }
                                if (!copyDocumentTreeToFile(uri, temporary!!)) {
                                    throw IllegalStateException("Unable to read all folder contents")
                                }
                                if (destination.exists()) {
                                    if (!overwrite) {
                                        throw IllegalStateException("The destination already exists")
                                    }
                                    val backupFile = File.createTempFile(
                                        ".rustdesk-import-backup-",
                                        ".tmp",
                                        parent
                                    )
                                    if (!backupFile.delete()) {
                                        throw IllegalStateException("Unable to prepare the destination backup")
                                    }
                                    backup = backupFile
                                    if (!destination.renameTo(backupFile)) {
                                        throw IllegalStateException("Unable to replace the destination")
                                    }
                                }
                                if (!temporary!!.renameTo(destination)) {
                                    val destinationBackup = backup
                                    if (destinationBackup != null &&
                                        !destinationBackup.renameTo(destination)
                                    ) {
                                        throw IllegalStateException(
                                            "Unable to move the imported folder and restore " +
                                                "the destination from $destinationBackup"
                                        )
                                    }
                                    throw IllegalStateException("Unable to move the imported folder")
                                }
                                temporary = null
                                val destinationBackup = backup
                                if (destinationBackup != null &&
                                    !destinationBackup.deleteRecursively()
                                ) {
                                    throw IllegalStateException(
                                        "Unable to remove the destination backup: $destinationBackup"
                                    )
                                }
                                backup = null
                                true
                            } catch (e: Exception) {
                                Log.e(logTag, "Failed to import directory", e)
                                false
                            } finally {
                                temporary?.deleteRecursively()
                            }
                            runOnUiThread { result.success(ok) }
                        }
                    }
                }
                EXPORT_FILES -> {
                    val paths = (call.arguments as? Map<*, *>)?.get("paths") as? List<*>
                    val documentLogs = (call.arguments as? Map<*, *>)?.get("documentLogs") == true
                    if (paths == null || (paths.isEmpty() && !documentLogs)) {
                        result.error("invalid_source", "The selected files are outside app-scoped storage", null)
                    } else {
                        val sources = paths.mapNotNull {
                            (it as? String)?.let(::canonicalExportSource)
                        }
                        val rejected = paths.size - sources.size
                        if (sources.isEmpty() && (!documentLogs ||
                            !(application as MainApplication).documentStorage.logs.hasPermission())) {
                            result.success(mapOf("exported" to 0, "failed" to rejected))
                        } else if (pendingPicker != null) {
                            result.error("picker_in_progress", "Another document picker is already open", null)
                        } else {
                            pendingPicker = PendingPicker.ExportFiles(
                                sources, rejected, result, documentLogs = documentLogs)
                            try {
                                startActivityForResult(
                                    Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                                        putExtra(Intent.EXTRA_TITLE, "Select the destination folder")
                                    },
                                    REQ_EXPORT_FILES
                                )
                            } catch (e: Exception) {
                                pendingPicker = null
                                result.error("picker_unavailable", e.message, null)
                            }
                        }
                    }
                }
                GET_VALUE -> {
                    if (call.arguments is String) {
                        if (call.arguments == KEY_IS_SUPPORT_VOICE_CALL) {
                            result.success(false)
                        } else {
                            result.error("-1", "No such key", null)
                        }
                    } else {
                        result.success(null)
                    }
                }
                "on_voice_call_started" -> result.success(false)
                "on_voice_call_closed" -> result.success(true)
                else -> {
                    result.error("-1", "No such method", null)
                }
            }
        }
    }

    private fun canonicalAppScopedFile(path: String): File? {
        val file = runCatching { File(path).canonicalFile }.getOrNull() ?: return null
        val allowedRoots = listOfNotNull(filesDir, getExternalFilesDir(null)).mapNotNull {
            runCatching { it.canonicalFile }.getOrNull()
        }
        return file.takeIf { candidate ->
            allowedRoots.any { root ->
                candidate == root || candidate.path.startsWith(root.path + File.separator)
            }
        }
    }

    private fun canonicalExportSource(path: String): File? {
        val original = File(path).absoluteFile
        val canonical = canonicalAppScopedFile(path) ?: return null
        return canonical.takeIf {
            original.path == canonical.path && (canonical.isFile || canonical.isDirectory)
        }
    }

    private fun snapshotExportSource(source: File): ExportSource? {
        val safeSource = canonicalExportSource(source.path) ?: return null
        if (safeSource.isFile) return ExportSource(safeSource, null)
        val sourceChildren = safeSource.listFiles() ?: return null
        val children = ArrayList<ExportSource>(sourceChildren.size)
        for (child in sourceChildren) {
            val snapshot = snapshotExportSource(child) ?: return null
            children.add(snapshot)
        }
        return ExportSource(safeSource, children)
    }

    private fun copyExportSourceToTree(
        treeUri: Uri,
        parentDocId: String,
        source: ExportSource
    ): Boolean {
        val children = source.children
        return if (children == null) {
            copyFileToTree(treeUri, parentDocId, source.file)
        } else {
            copyDirToTree(treeUri, parentDocId, source)
        }
    }

    private fun treeDisplayName(treeUri: Uri): String? {
        return try {
            val rootDocId = DocumentsContract.getTreeDocumentId(treeUri)
            val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, rootDocId)
            contentResolver.query(
                docUri,
                arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
                null,
                null,
                null
            )?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }
        } catch (e: Exception) {
            Log.w(logTag, "Failed to read selected folder name", e)
            null
        }
    }

    private fun copyDocumentTreeToFile(treeUri: Uri, destinationDir: File): Boolean {
        val rootDocId = DocumentsContract.getTreeDocumentId(treeUri)
        return copyChildrenToFile(treeUri, rootDocId, destinationDir)
    }

    private fun copyChildrenToFile(
        treeUri: Uri,
        parentDocId: String,
        destinationDir: File
    ): Boolean {
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
        var ok = true
        val destinationNames = HashSet<String>()
        val cursor = contentResolver.query(childrenUri, childColumns, null, null, null)
            ?: return false
        cursor.use {
            while (cursor.moveToNext()) {
                val docId = cursor.getString(0)
                val name = cursor.getString(1)
                val mime = cursor.getString(2)
                val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                if (name != null && !destinationNames.add(name)) {
                    ok = false
                    continue
                }
                val destination = safeDestinationChild(destinationDir, name)
                if (destination == null || destination.exists()) {
                    ok = false
                    continue
                }
                if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                    if (!destination.mkdirs() && !destination.isDirectory) {
                        ok = false
                        continue
                    }
                    if (!copyChildrenToFile(treeUri, docId, destination)) {
                        ok = false
                    }
                } else if (!copyDocumentToFile(docUri, destination)) {
                    ok = false
                }
            }
        }
        return ok
    }

    private fun safeDestinationChild(destinationDir: File, name: String?): File? {
        if (name.isNullOrEmpty() || name == "." || name == ".." ||
            name.indexOf('\u0000') >= 0 || name.contains('/') || name.contains('\\')) {
            return null
        }
        val parent = runCatching { destinationDir.canonicalFile }.getOrNull() ?: return null
        val child = runCatching { File(parent, name).canonicalFile }.getOrNull() ?: return null
        return child.takeIf { it.path.startsWith(parent.path + File.separator) }
    }

    private fun copyDocumentToFile(uri: Uri, destination: File): Boolean {
        return try {
            destination.parentFile?.mkdirs()
            if (destination.exists() && !destination.delete()) {
                return false
            }
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(destination).use { output -> input.copyTo(output) }
            } != null
        } catch (e: Exception) {
            Log.e(logTag, "Failed to copy document to $destination", e)
            false
        }
    }

    private fun copyFileToTree(treeUri: Uri, parentDocId: String, source: File): Boolean {
        val safeSource = canonicalExportSource(source.path)?.takeIf { it.isFile } ?: return false
        return try {
            val mime = MimeTypeMap.getSingleton()
                .getMimeTypeFromExtension(safeSource.extension.lowercase())
                ?: "application/octet-stream"
            val parentUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, parentDocId)
            val docUri = DocumentsContract.createDocument(
                contentResolver,
                parentUri,
                mime,
                safeSource.name
            ) ?: return false
            contentResolver.openOutputStream(docUri, "wt")?.use { output ->
                FileInputStream(safeSource).use { input -> input.copyTo(output) }
            } ?: return false
            true
        } catch (e: Exception) {
            Log.e(logTag, "Failed to export file $safeSource", e)
            false
        }
    }

    private fun copyDirToTree(
        treeUri: Uri,
        parentDocId: String,
        source: ExportSource
    ): Boolean {
        val children = source.children ?: return false
        val safeSource = canonicalExportSource(source.file.path)?.takeIf { it.isDirectory }
            ?: return false
        val parentUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, parentDocId)
        var dirDocId = findChildDocId(treeUri, parentDocId, safeSource.name)
        if (dirDocId == null) {
            dirDocId = try {
                DocumentsContract.createDocument(
                    contentResolver,
                    parentUri,
                    DocumentsContract.Document.MIME_TYPE_DIR,
                    safeSource.name
                )?.let { DocumentsContract.getDocumentId(it) }
            } catch (e: Exception) {
                Log.e(logTag, "Failed to create folder ${safeSource.name}", e)
                null
            }
        }
        if (dirDocId == null) return false

        var ok = true
        children.forEach { child ->
            val childOk = copyExportSourceToTree(treeUri, dirDocId, child)
            if (!childOk) ok = false
        }
        return ok
    }

    private fun findChildDocId(treeUri: Uri, parentDocId: String, name: String): String? {
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
        val cursor = contentResolver.query(childrenUri, childColumns, null, null, null)
            ?: throw IllegalStateException("Unable to query destination folder")
        cursor.use {
            while (cursor.moveToNext()) {
                if (cursor.getString(1) == name &&
                    cursor.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR
                ) {
                    return cursor.getString(0)
                }
            }
        }
        return null
    }

    private val childColumns = arrayOf(
        DocumentsContract.Document.COLUMN_DOCUMENT_ID,
        DocumentsContract.Document.COLUMN_DISPLAY_NAME,
        DocumentsContract.Document.COLUMN_MIME_TYPE
    )

    private fun displayName(uri: Uri): String? {
        return try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getString(0) else null
            }
        } catch (e: Exception) {
            Log.w(logTag, "Failed to read selected document name", e)
            null
        }
    }

    private fun setCodecInfo() {
        val codecList = MediaCodecList(MediaCodecList.REGULAR_CODECS)
        val codecs = codecList.codecInfos
        val codecArray = JSONArray()

        val windowManager = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val wh = getScreenSize(windowManager)
        var w = wh.first
        var h = wh.second
        val align = 64
        w = (w + align - 1) / align * align
        h = (h + align - 1) / align * align
        codecs.forEach { codec ->
            val codecObject = JSONObject()
            codecObject.put("name", codec.name)
            codecObject.put("is_encoder", codec.isEncoder)
            var hw: Boolean? = null;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                hw = codec.isHardwareAccelerated
            } else {
                // https://chromium.googlesource.com/external/webrtc/+/HEAD/sdk/android/src/java/org/webrtc/MediaCodecUtils.java#29
                // https://chromium.googlesource.com/external/webrtc/+/master/sdk/android/api/org/webrtc/HardwareVideoEncoderFactory.java#229
                if (listOf("OMX.google.", "OMX.SEC.", "c2.android").any { codec.name.startsWith(it, true) }) {
                    hw = false
                } else if (listOf("c2.qti", "OMX.qcom.video", "OMX.Exynos", "OMX.hisi", "OMX.MTK", "OMX.Intel", "OMX.Nvidia").any { codec.name.startsWith(it, true) }) {
                    hw = true
                }
            }
            if (hw != true) {
                return@forEach
            }
            codecObject.put("hw", hw)
            var mime_type = ""
            codec.supportedTypes.forEach { type ->
                if (listOf("video/avc", "video/hevc").contains(type)) { // "video/x-vnd.on2.vp8", "video/x-vnd.on2.vp9", "video/av01"
                    mime_type = type;
                }
            }
            if (mime_type.isNotEmpty()) {
                codecObject.put("mime_type", mime_type)
                val caps = codec.getCapabilitiesForType(mime_type)
                if (codec.isEncoder) {
                    // Encoder's max_height and max_width are interchangeable
                    if (!caps.videoCapabilities.isSizeSupported(w,h) && !caps.videoCapabilities.isSizeSupported(h,w)) {
                        return@forEach
                    }
                }
                codecObject.put("min_width", caps.videoCapabilities.supportedWidths.lower)
                codecObject.put("max_width", caps.videoCapabilities.supportedWidths.upper)
                codecObject.put("min_height", caps.videoCapabilities.supportedHeights.lower)
                codecObject.put("max_height", caps.videoCapabilities.supportedHeights.upper)
                val surface = caps.colorFormats.contains(COLOR_FormatSurface);
                codecObject.put("surface", surface)
                val nv12 = caps.colorFormats.contains(COLOR_FormatYUV420SemiPlanar)
                codecObject.put("nv12", nv12)
                if (!(nv12 || surface)) {
                    return@forEach
                }
                codecObject.put("min_bitrate", caps.videoCapabilities.bitrateRange.lower / 1000)
                codecObject.put("max_bitrate", caps.videoCapabilities.bitrateRange.upper / 1000)
                if (!codec.isEncoder) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        codecObject.put("low_latency", caps.isFeatureSupported(MediaCodecInfo.CodecCapabilities.FEATURE_LowLatency))
                    }
                }
                if (!codec.isEncoder) {
                    return@forEach
                }
                codecArray.put(codecObject)
            }
        }
        val result = JSONObject()
        result.put("version", Build.VERSION.SDK_INT)
        result.put("w", w)
        result.put("h", h)
        result.put("codecs", codecArray)
        FFI.setCodecInfo(result.toString())
    }

}
