import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common/shared_state.dart';
import 'package:flutter_hbb/common/widgets/toolbar.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/mobile/widgets/desktop_input_cursor.dart';
import 'package:flutter_hbb/mobile/widgets/floating_mouse.dart';
import 'package:flutter_hbb/mobile/widgets/floating_mouse_widgets.dart';
import 'package:flutter_hbb/mobile/widgets/gesture_help.dart';
import 'package:flutter_hbb/models/chat_model.dart';
import 'package:flutter_hbb/models/android_desktop_gestures.dart';
import 'package:flutter_keyboard_visibility/flutter_keyboard_visibility.dart';
import 'package:flutter_svg/svg.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

import '../../common.dart';
import '../../common/widgets/overlay.dart';
import '../../common/widgets/dialog.dart';
import '../../common/widgets/remote_input.dart';
import '../../models/input_model.dart';
import '../../models/model.dart';
import '../../models/platform_model.dart';
import '../../models/shortcut_model.dart';
import '../../utils/image.dart';
import '../widgets/dialog.dart';
import '../widgets/custom_scale_widget.dart';

final initText = '1' * 1024;

enum _AndroidInputChoice {
  mouse, touch, desktop, help, keyboardCapture, inputDiagnostics
}

const _desktopInputOption = 'android-desktop-input-mode';

// Workaround for Android (default input method, Microsoft SwiftKey keyboard) when using physical keyboard.
// When connecting a physical keyboard, `KeyEvent.physicalKey.usbHidUsage` are wrong is using Microsoft SwiftKey keyboard.
// https://github.com/flutter/flutter/issues/159384
// https://github.com/flutter/flutter/issues/159383
void _disableAndroidSoftKeyboard({bool? isKeyboardVisible}) {
  if (isAndroid) {
    if (isKeyboardVisible != true) {
      // `enable_soft_keyboard` will be set to `true` when clicking the keyboard icon, in `openKeyboard()`.
      gFFI.invokeMethod("enable_soft_keyboard", false);
    }
  }
}

bool handleMobileLocalKeyEvent(KeyEvent event,
    {required bool remoteFocused, required InputModel inputModel}) {
  if (event is KeyUpEvent && inputModel.isViewOnly) {
    // View-only skips normal modifier cleanup; stale physical keys would
    // otherwise look like touch selections in the input helper.
    inputModel.handleKeyUpEventModifiers(event);
  }
  if (!remoteFocused &&
      event is KeyUpEvent &&
      const [
        PhysicalKeyboardKey.controlLeft,
        PhysicalKeyboardKey.controlRight,
        PhysicalKeyboardKey.altLeft,
        PhysicalKeyboardKey.altRight,
        PhysicalKeyboardKey.shiftLeft,
        PhysicalKeyboardKey.shiftRight,
        PhysicalKeyboardKey.metaLeft,
        PhysicalKeyboardKey.metaRight,
      ].contains(event.physicalKey)) {
    // Local UI may consume key-ups while the remote input path still owns
    // the modifiers pressed before focus moved.
    inputModel.handleKeyEvent(event);
  }
  return false;
}

class RemotePage extends StatefulWidget {
  RemotePage(
      {Key? key,
      required this.id,
      this.loginMethod = '',
      this.password,
      this.isSharedPassword,
      this.forceRelay})
      : super(key: key);

  final String id;
  final String loginMethod;
  final String? password;
  final bool? isSharedPassword;
  final bool? forceRelay;

  @override
  State<RemotePage> createState() => _RemotePageState(id);
}

class _RemotePageState extends State<RemotePage> with WidgetsBindingObserver {
  Timer? _timer;
  bool _showBar = !isWebDesktop;
  bool _showGestureHelp = false;
  String _value = '';
  Orientation? _currentOrientation;
  final _uniqueKey = UniqueKey();
  Timer? _iosKeyboardWorkaroundTimer;

  final _blockableOverlayState = BlockableOverlayState();

  final keyboardVisibilityController = KeyboardVisibilityController();
  StreamSubscription<bool>? keyboardSubscription;
  final FocusNode _mobileFocusNode = FocusNode();
  final FocusNode _physicalFocusNode = FocusNode();
  var _showEdit = false; // use soft keyboard
  bool _useDesktopInput = true;
  final _inputModeRevision = 0.obs;
  bool get _desktopInput =>
      isAndroid && _useDesktopInput && !gFFI.ffiModel.isPeerAndroid;
  final _desktopCanvasKey = GlobalKey();
  static const _desktopGestures = MethodChannel('rustdesk/desktop_input_gestures');
  final _wheelZoom = DesktopPinchZoom();
  Offset? _pinchAnchor;
  bool _remotePinch = false;

  // Opt in per connection. Merely installing this version never captures keys.
  bool _keyboardCaptureSupported = false;
  bool _keyboardCaptureOptIn = false;
  bool _keyboardCaptureRequested = false;
  bool _captureSyncQueued = false;
  bool _desktopDisposing = false;
  bool _desktopAppResumed = true;
  bool _inputMenuOpen = false;
  bool _inputDiagnosticsOpen = false;
  bool _focusRestorePending = true;
  bool _lastRouteCurrent = false;
  bool _lastReady = false;
  bool _sessionStarted = false;
  bool _nativeSessionBegun = false;
  bool _nativeWindowFocused = false;
  bool _firstImageCallbackSeen = false;
  int _inputRevision = 0;
  int _configurationRetries = 0;
  int _layoutRetries = 0;
  int _pinchAcceptedCount = 0;
  String? _lastInputFingerprint;
  String? _lastNativeState;
  String? _lastConfig;
  Timer? _nativeRetryTimer;
  Timer? _layoutRetryTimer;
  Timer? _focusRetryTimer;
  int _focusRetries = 0;
  Worker? _desktopReadyWorker;
  Worker? _desktopPeerWorker;
  Worker? _desktopDialogWorker;

  static int _desktopGenerationCounter = 0;
  static int _activeDesktopGeneration = 0;
  final int _desktopGeneration = ++_desktopGenerationCounter;
  static final _inputTrace = DesktopInputTrace();
  static Future<void> _androidCleanupTail = Future<void>.value();
  Future<void>? _previousAndroidCleanup;
  Completer<void>? _androidCleanupDone;

  Worker? _waylandKeyboardGateWorker;
  bool _waylandKeyboardGateInitialized = false;

  InputModel get inputModel => gFFI.inputModel;
  SessionID get sessionId => gFFI.sessionId;

  final TextEditingController _textController =
      TextEditingController(text: initText);

  _RemotePageState(String id);

  @override
  void initState() {
    super.initState();
    if (isAndroid) {
      // The mobile FFI/session ID is reused. Do not start another page while
      // an earlier page is still closing or clearing that shared model.
      final previous = _androidCleanupTail;
      _previousAndroidCleanup = previous;
      _androidCleanupDone = Completer<void>();
      _androidCleanupTail = _androidCleanupDone!.future;
      unawaited(previous.then<void>((_) {
        if (!mounted || _desktopDisposing) {
          _completeAndroidCleanup();
          return;
        }
        _initializeRemoteSession();
        if (mounted) setState(() {});
      }));
    } else {
      _initializeRemoteSession();
    }
  }

  void _initializeRemoteSession() {
    _sessionStarted = true;
    initSharedStates(widget.id);
    gFFI.chatModel.voiceCallStatus.value = VoiceCallStatus.notStarted;
    gFFI.dialogManager.loadMobileActionsOverlayVisible();
    if (isAndroid) {
      _useDesktopInput = bind.mainGetLocalOption(key: _desktopInputOption) != 'N';
      _activeDesktopGeneration = _desktopGeneration;
      _desktopGestures.setMethodCallHandler(_onDesktopGesture);
      _desktopAppResumed = WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      _physicalFocusNode.addListener(_onDesktopKeyboardFocus);
      gFFI.ffiModel.addListener(_queueDesktopInputSync);
      _desktopReadyWorker = ever(gFFI.ffiModel.waitForFirstImage, (bool waiting) {
        if (!_ownsDesktopInput) return;
        if (waiting) {
          _firstImageCallbackSeen = false;
          _lastReady = false;
          _focusRestorePending = true;
          _layoutRetries = 0;
          _suspendDesktopInput();
          _pinchAnchor = null;
          _wheelZoom.reset();
          inputModel.prepareAndroidDesktopInput();
          inputModel.resetMouseButtonsForReconnect();
          _inputTrace.record('page=$_desktopGeneration waiting for first frame');
        }
        _queueDesktopInputSync();
      });
      _desktopPeerWorker = ever(gFFI.ffiModel.pi.isSet, (bool ready) {
        if (_ownsDesktopInput) _queueDesktopInputSync();
      });
      _desktopDialogWorker = ever(gFFI.dialogManager.hasOpenDialog, (bool open) {
        if (!_ownsDesktopInput) return;
        if (open) {
          _suspendDesktopInput();
        } else {
          _focusRestorePending = true;
        }
        _queueDesktopInputSync();
      });
      inputModel.nativeDesktopControl = false;
      inputModel.resetAndroidDesktopInputCounters();
      inputModel.prepareAndroidDesktopInput();
      _inputTrace.record('page=$_desktopGeneration begin');
      unawaited(_beginNativeInputSession());
    }
    gFFI.imageModel.addCallbackOnFirstImage((String peerId) {
      if (!mounted || _desktopDisposing) return;
      if (isAndroid) {
        if (!_ownsDesktopInput) return;
        _firstImageCallbackSeen = true;
        _inputTrace.record('page=$_desktopGeneration first image canvas configured');
        _queueDesktopInputSync();
      }
      gFFI.recordingModel
          .updateStatus(bind.sessionGetIsRecording(sessionId: gFFI.sessionId));
      if (gFFI.recordingModel.start) {
        showToast(translate('Automatically record outgoing sessions'));
      }
      _disableAndroidSoftKeyboard(
          isKeyboardVisible: keyboardVisibilityController.isVisible);
      // Seed shortcut action callbacks once the session is ready, so that
      // global keyboard shortcuts work even if the user never opens the
      // toolbar menu. The returned list is intentionally discarded — the
      // side effect of registering callbacks (inside toolbarControls) is
      // what we want here.
      if (mounted) {
        toolbarControls(context, widget.id, gFFI);
        // Mobile has no DesktopTabController, so tab-switch shortcuts will
        // log a no-handler debug line if a user binds one.
        registerSessionShortcutActions(gFFI);
        _registerMobileChatShortcut();
        registerToolbarShortcuts(context, widget.id, gFFI);
      }
    });
    gFFI.ffiModel.updateEventListener(sessionId, widget.id);
    gFFI.start(
      widget.id,
      loginMethod: widget.loginMethod,
      password: widget.password,
      isSharedPassword: widget.isSharedPassword,
      forceRelay: widget.forceRelay,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _desktopDisposing) return;
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: []);
      // A fast first image or a login dialog can already have arrived.
      if (gFFI.ffiModel.waitForFirstImage.value &&
          !gFFI.dialogManager.hasOpenDialog.value) {
        gFFI.dialogManager
            .showLoading(translate('Connecting...'), onCancel: closeConnection);
      }
      _queueDesktopInputSync();
    });
    WakelockManager.enable(_uniqueKey);
    if (!isAndroid || !_desktopInput) _physicalFocusNode.requestFocus();
    HardwareKeyboard.instance.addHandler(_handleLocalKeyEvent);
    gFFI.inputModel.listenToMouse(true);
    gFFI.qualityMonitorModel.checkShowQualityMonitor(sessionId);
    keyboardSubscription =
        keyboardVisibilityController.onChange.listen(onSoftKeyboardChanged);
    gFFI.chatModel
        .changeCurrentKey(MessageKey(widget.id, ChatModel.clientModeID));
    _blockableOverlayState.applyFfi(gFFI);
    WidgetsBinding.instance.addObserver(this);

    inputModel.keyboardInputAllowed = true;

    // Wayland sessions may use clipboard-based text input on the controlled side.
    // Require explicit user confirmation before allowing soft-keyboard and
    // clipboard-assisted text input. Physical keyboard events are not gated here.
    _waylandKeyboardGateWorker = ever(gFFI.ffiModel.pi.isSet, (bool isSet) {
      if (isSet) {
        _initWaylandKeyboardGateIfNeeded();
      }
    });
    if (gFFI.ffiModel.pi.isSet.value) {
      _initWaylandKeyboardGateIfNeeded();
    }
  }

  void _completeAndroidCleanup() {
    final done = _androidCleanupDone;
    if (done != null && !done.isCompleted) done.complete();
  }

  @override
  void dispose() {
    _desktopDisposing = true;
    if (!_sessionStarted) {
      _mobileFocusNode.dispose();
      _physicalFocusNode.dispose();
      _textController.dispose();
      final previous = _previousAndroidCleanup;
      if (previous != null) {
        unawaited(previous.then<void>((_) => _completeAndroidCleanup()));
      } else {
        _completeAndroidCleanup();
      }
      super.dispose();
      return;
    }
    if (isAndroid) {
      _nativeRetryTimer?.cancel();
      _layoutRetryTimer?.cancel();
      _focusRetryTimer?.cancel();
      _physicalFocusNode.removeListener(_onDesktopKeyboardFocus);
      gFFI.ffiModel.removeListener(_queueDesktopInputSync);
      _desktopReadyWorker?.dispose();
      _desktopPeerWorker?.dispose();
      _desktopDialogWorker?.dispose();
      if (_activeDesktopGeneration == _desktopGeneration) {
        inputModel.setDesktopKeyboardCaptureTracking(false);
        inputModel.nativeDesktopControl = false;
        unawaited(_desktopGestures.invokeMethod<bool>('end_input_session', {
          'generation': _desktopGeneration,
        }).then<void>((_) {}, onError: (Object _) {}));
        _desktopGestures.setMethodCallHandler(null);
        _activeDesktopGeneration = 0;
      }
      _inputTrace.record('page=$_desktopGeneration end '
          'flutter=${inputModel.androidDesktopInputCounters} '
          'acceptedPinches=$_pinchAcceptedCount');
    }
    _pinchAnchor = null;
    HardwareKeyboard.instance.removeHandler(_handleLocalKeyEvent);
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _iosKeyboardWorkaroundTimer?.cancel();
    _waylandKeyboardGateWorker?.dispose();
    // Close the transport once, up-front. The old gFFI.close() invoked the
    // same mobile session ID again after awaits, risking a new connection.
    final transportClose = bind.sessionClose(sessionId: sessionId);
    gFFI.dialogManager.hideMobileActionsOverlay(store: false);
    gFFI.inputModel.listenToMouse(false);
    gFFI.imageModel.disposeImage();
    gFFI.cursorModel.disposeImages();
    _mobileFocusNode.dispose();
    _physicalFocusNode.dispose();
    _textController.dispose();
    clearWaylandKeyboardPromptSuppressedForConnection(sessionId.toString());
    inputModel.keyboardInputAllowed = true;
    super.dispose();
    unawaited(_finishRemoteCleanup(transportClose));
  }

  Future<void> _finishRemoteCleanup(Future<void> transportClose) async {
    try {
      try {
        await transportClose;
      } catch (error) {
        debugPrint('Remote transport close failed: $error');
      }
      await gFFI.invokeMethod("enable_soft_keyboard", true);
      await gFFI.close(closeSession: false);
    } catch (error) {
      debugPrint('Remote model cleanup failed: $error');
    } finally {
      try {
        gFFI.dialogManager.dismissAll();
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual,
            overlays: SystemUiOverlay.values);
        WakelockManager.disable(_uniqueKey);
        await keyboardSubscription?.cancel();
        removeSharedStates(widget.id);
        gFFI.chatModel.onVoiceCallClosed("End connection");
      } finally {
        _completeAndroidCleanup();
      }
    }
  }

  bool get _ownsDesktopInput => isAndroid && mounted && _sessionStarted &&
      !_desktopDisposing && _activeDesktopGeneration == _desktopGeneration;

  bool get _localDesktopUiActive => _inputMenuOpen || _inputDiagnosticsOpen ||
      gFFI.dialogManager.hasOpenDialog.value || _showEdit || _showGestureHelp ||
      keyboardVisibilityController.isVisible ||
      gFFI.chatModel.chatWindowOverlayEntry != null;

  RenderBox? get _desktopCanvasBox {
    final box = _desktopCanvasKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize ||
        box.size.isEmpty || !box.size.isFinite) return null;
    return box;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_sessionStarted || _desktopDisposing) return;
    if (isAndroid) _desktopAppResumed = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.resumed) {
      trySyncClipboard();
      if (_ownsDesktopInput) {
        _focusRestorePending = true;
        _focusRetries = 0;
        _configurationRetries = 0;
        _queueDesktopInputSync();
      }
    } else if (_ownsDesktopInput) {
      _suspendDesktopInput();
      _pinchAnchor = null;
      inputModel.nativeDesktopControl = false;
    }
  }

  Future<void> _beginNativeInputSession() async {
    try {
      final state = await _desktopGestures.invokeMapMethod<String, dynamic>(
          'begin_input_session', {'generation': _desktopGeneration});
      if (!_ownsDesktopInput) return;
      if (state == null || state['accepted'] != true ||
          state['generation'] != _desktopGeneration) {
        throw StateError('native input session rejected');
      }
      _nativeSessionBegun = true;
      _configurationRetries = 0;
      _acceptNativeInputState(state);
      _queueDesktopInputSync();
    } catch (_) {
      if (!_ownsDesktopInput) return;
      _inputTrace.record('page=$_desktopGeneration begin failed');
      if (_configurationRetries++ < 2) {
        _nativeRetryTimer?.cancel();
        _nativeRetryTimer = Timer(const Duration(milliseconds: 150), () {
          if (_ownsDesktopInput) unawaited(_beginNativeInputSession());
        });
      }
    }
  }

  void _onDesktopKeyboardFocus() {
    if (!_ownsDesktopInput) return;
    if (!_physicalFocusNode.hasPrimaryFocus) {
      // Gesture availability does not require Flutter keyboard focus.
      _sendDesktopInputConfig(_lastReady && _desktopAppResumed &&
          _desktopInput && !_localDesktopUiActive && _lastRouteCurrent,
          false, false);
    }
    _queueDesktopInputSync();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (isAndroid) ModalRoute.of(context);
    _queueDesktopInputSync();
  }

  void _queueDesktopInputSync() {
    if (!_ownsDesktopInput || _captureSyncQueued) return;
    _captureSyncQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _captureSyncQueued = false;
      if (!_ownsDesktopInput) return;
      final ffi = gFFI.ffiModel;
      final routeCurrent = ModalRoute.of(context)?.isCurrent == true;
      if (routeCurrent && !_lastRouteCurrent) _focusRestorePending = true;
      _lastRouteCurrent = routeCurrent;
      final decision = DesktopInputReadiness(
        peerKnown: ffi.pi.isSet.value && ffi.pi.displays.isNotEmpty,
        firstFrame: !ffi.waitForFirstImage.value,
        canvasReady: _desktopCanvasBox != null,
        foreground: _desktopAppResumed,
        desktopMode: _desktopInput,
        routeCurrent: routeCurrent,
        localUiActive: _localDesktopUiActive,
        canControl: ffi.keyboard && !ffi.viewOnly && !inputModel.isViewCamera,
        canvasFocused: _physicalFocusNode.hasPrimaryFocus,
        captureSupported: _keyboardCaptureSupported,
        captureOptedIn: _keyboardCaptureOptIn,
      );
      if (_lastInputFingerprint != decision.fingerprint) {
        _lastInputFingerprint = decision.fingerprint;
        _inputTrace.record('page=$_desktopGeneration ${decision.diagnostic} '
            'firstCallback=$_firstImageCallbackSeen');
      }
      if (decision.sessionReady && !_lastReady) {
        inputModel.prepareAndroidDesktopInput();
        _focusRestorePending = true;
        _layoutRetries = 0;
      }
      _lastReady = decision.sessionReady;
      if (decision.mayRestoreFocus && _focusRestorePending) {
        if (!_physicalFocusNode.hasPrimaryFocus &&
            _physicalFocusNode.context != null &&
            _physicalFocusNode.canRequestFocus) {
          _physicalFocusNode.requestFocus();
          // Focus change listener will re-evaluate after focus actually lands.
        }
        if (_physicalFocusNode.hasPrimaryFocus) {
          _focusRestorePending = false;
          _focusRetries = 0;
        } else if (_focusRetries++ < 4) {
          _focusRetryTimer?.cancel();
          _focusRetryTimer = Timer(const Duration(milliseconds: 100),
              _queueDesktopInputSync);
        }
      }
      _sendDesktopInputConfig(decision.gestures, decision.capture,
          decision.mayRestoreFocus && decision.canvasFocused);
      // A frame notification can precede insertion/layout of the actual canvas.
      // A bounded retry is supplemental to the reactive state and focus events.
      if (decision.peerKnown && decision.firstFrame && !decision.canvasReady &&
          _layoutRetries++ < 5) {
        _layoutRetryTimer?.cancel();
        _layoutRetryTimer = Timer(const Duration(milliseconds: 100),
            _queueDesktopInputSync);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _suspendDesktopInput() {
    _pinchAnchor = null;
    _wheelZoom.reset();
    _sendDesktopInputConfig(false, false, false);
  }

  void _sendDesktopInputConfig(bool gestures, bool capture, bool focus) {
    if (!_ownsDesktopInput) return;
    if (!capture) {
      _keyboardCaptureRequested = false;
      inputModel.setDesktopKeyboardCaptureTracking(false);
    }
    if (!_nativeSessionBegun) return;
    final signature = '$gestures/$capture/$focus';
    if (_lastConfig == signature) return;
    _lastConfig = signature;
    _keyboardCaptureRequested = capture;
    final revision = ++_inputRevision;
    // Track the held HID identities before the native capture window opens.
    if (capture) inputModel.setDesktopKeyboardCaptureTracking(true);
    unawaited(_desktopGestures.invokeMapMethod<String, dynamic>(
        'configure_input_session', {
      'generation': _desktopGeneration, 'revision': revision,
      'gestures': gestures, 'capture': capture, 'focus': focus,
    }).then<void>((state) {
      if (!_ownsDesktopInput || revision != _inputRevision) return;
      if (state == null || state['accepted'] != true) {
        _configurationFailed(revision);
        return;
      }
      _configurationRetries = 0;
      _acceptNativeInputState(state);
    }, onError: (Object _) => _configurationFailed(revision)));
  }

  void _configurationFailed(int revision) {
    if (!_ownsDesktopInput || revision != _inputRevision) return;
    _lastConfig = null;
    _keyboardCaptureRequested = false;
    inputModel.setDesktopKeyboardCaptureTracking(false);
    _inputTrace.record('page=$_desktopGeneration config revision=$revision failed');
    if (_configurationRetries++ < 2) {
      _nativeRetryTimer?.cancel();
      _nativeRetryTimer = Timer(const Duration(milliseconds: 150),
          _queueDesktopInputSync);
    }
  }

  void _acceptNativeInputState(Map<dynamic, dynamic> state) {
    if (!_ownsDesktopInput || state['generation'] != _desktopGeneration ||
        state['accepted'] != true) return;
    final revision = state['revision'];
    if (revision is! int || revision < _inputRevision) return;
    final supported = state['capture_supported'] == true;
    if (_keyboardCaptureSupported != supported) {
      setState(() => _keyboardCaptureSupported = supported);
    }
    final windowFocused = state['window_focus'] == true;
    if (windowFocused && !_nativeWindowFocused) {
      _focusRestorePending = true;
      _focusRetries = 0;
      _queueDesktopInputSync();
    }
    _nativeWindowFocused = windowFocused;
    inputModel.setDesktopKeyboardCaptureTracking(
        _keyboardCaptureRequested && state['capture_active'] == true);
    inputModel.nativeDesktopControl = state['ctrl'] == true;
    final message = 'page=$_desktopGeneration native $state';
    if (_lastNativeState != message) {
      _lastNativeState = message;
      _inputTrace.record(message);
    }
  }

  Offset? _canvasPoint(Offset global) {
    if (!_ownsDesktopInput || ModalRoute.of(context)?.isCurrent != true ||
        _localDesktopUiActive || !gFFI.ffiModel.pi.isSet.value ||
        gFFI.ffiModel.waitForFirstImage.value) return null;
    final box = _desktopCanvasBox;
    if (box == null) return null;
    final local = box.globalToLocal(global);
    if (!(Offset.zero & box.size).contains(local) ||
        gFFI.cursorModel.shouldBlock(local.dx, local.dy)) return null;
    return local;
  }

  void _restoreDesktopPointerFocus(Offset global) {
    if (_ownsDesktopInput && !_physicalFocusNode.hasPrimaryFocus &&
        _canvasPoint(global) != null) {
      _focusRestorePending = true;
      _focusRetries = 0;
      _queueDesktopInputSync();
    }
  }

  Future<dynamic> _onDesktopGesture(MethodCall call) async {
    if (!_ownsDesktopInput) return;
    final args = call.arguments;
    if (args is! Map || args['generation'] != _desktopGeneration) return;
    if (call.method == 'input_state') {
      _acceptNativeInputState(args);
      return;
    }
    if (call.method == 'ctrl_state') {
      inputModel.nativeDesktopControl = args['pressed'] == true;
      return;
    }
    if (call.method == 'pinch_end') {
      _pinchAnchor = null;
      _wheelZoom.reset();
      return;
    }
    if (!_desktopInput) return;
    final control = args['ctrl'] == true || inputModel.desktopControlPressed;
    if (call.method == 'pinch_begin') {
      _pinchAnchor = null;
      _wheelZoom.reset();
      final x = args['x'];
      final y = args['y'];
      if (x is! num || y is! num || !x.isFinite || !y.isFinite) return;
      final pixelRatio = MediaQuery.of(context).devicePixelRatio;
      final global = Offset(x.toDouble() / pixelRatio, y.toDouble() / pixelRatio);
      _pinchAnchor = _canvasPoint(global);
      if (_pinchAnchor != null) _pinchAcceptedCount++;
      _remotePinch = control;
      if (_pinchAnchor != null && control) _restoreDesktopPointerFocus(global);
      return;
    }
    if (call.method != 'pinch_update') return;
    final anchor = _pinchAnchor;
    final ratio = args['ratio'];
    if (anchor == null || ratio is! num || !ratio.isFinite || ratio <= 0) return;
    if (ModalRoute.of(context)?.isCurrent != true || _localDesktopUiActive ||
        gFFI.cursorModel.shouldBlock(anchor.dx, anchor.dy)) {
      _pinchAnchor = null;
      return;
    }
    // Lock the interpretation at gesture start; releasing Ctrl mid-gesture
    // stops remote zoom instead of suddenly scaling the local canvas.
    if (_remotePinch) {
      if (!control) {
        _pinchAnchor = null;
        return;
      }
      inputModel.sendDesktopPinchWheel(_wheelZoom.wheelSteps(ratio.toDouble()));
    } else if (!gFFI.canvasModel.locked) {
      gFFI.canvasModel.updateScale(ratio.toDouble().clamp(0.25, 4.0).toDouble(),
          anchor);
    }
  }

  _AndroidInputChoice get _androidInputChoice => _desktopInput
      ? _AndroidInputChoice.desktop
      : (gFFI.ffiModel.touchMode ? _AndroidInputChoice.touch : _AndroidInputChoice.mouse);

  void _inputMenuClosed() {
    _inputMenuOpen = false;
    _focusRestorePending = true;
    _focusRetries = 0;
    _queueDesktopInputSync();
  }

  Future<void> _showInputDiagnostics() async {
    if (!_ownsDesktopInput) return;
    _inputDiagnosticsOpen = true;
    _suspendDesktopInput();
    String snapshot = 'unavailable';
    try {
      final state = await _desktopGestures.invokeMapMethod<String, dynamic>(
          'input_snapshot', {'generation': _desktopGeneration});
      if (state != null && state['generation'] == _desktopGeneration) {
        snapshot = state.toString();
      }
    } catch (_) {}
    if (!_ownsDesktopInput) return;
    final report = 'Alpha 9 input state diagnostics (no typed text)\n'
        'Native snapshot: $snapshot\n'
        'Flutter counters: ${inputModel.androidDesktopInputCounters} '
        'acceptedPinches=$_pinchAcceptedCount\n\n${_inputTrace.report}';
    await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(
      title: Text(translate('Input state diagnostics')),
      content: SizedBox(width: 520, child: SingleChildScrollView(
        child: SelectableText(report, style: const TextStyle(fontSize: 12)),
      )),
      actions: [
        TextButton(onPressed: () {
          Clipboard.setData(ClipboardData(text: report));
          Navigator.of(dialogContext).pop();
        }, child: Text(translate('Copy'))),
        TextButton(onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(translate('Close'))),
      ],
    ));
    if (_ownsDesktopInput) {
      _inputDiagnosticsOpen = false;
      _focusRestorePending = true;
      _focusRetries = 0;
      _queueDesktopInputSync();
    }
  }

  void _selectAndroidInput(_AndroidInputChoice choice) {
    _inputMenuClosed();
    if (choice == _AndroidInputChoice.inputDiagnostics) {
      unawaited(_showInputDiagnostics());
      return;
    }
    if (choice == _AndroidInputChoice.keyboardCapture) {
      if (!_keyboardCaptureSupported || !_desktopInput) return;
      setState(() => _keyboardCaptureOptIn = !_keyboardCaptureOptIn);
      if (!_keyboardCaptureOptIn) _suspendDesktopInput();
      _focusRestorePending = true;
      _queueDesktopInputSync();
      return;
    }
    if (choice == _AndroidInputChoice.help) {
      setState(() => _showGestureHelp = true);
      _suspendDesktopInput();
      return;
    }
    final desktop = choice == _AndroidInputChoice.desktop;
    final touch = choice == _AndroidInputChoice.touch;
    setState(() {
      _showGestureHelp = false;
      _useDesktopInput = desktop;
      if (!desktop && gFFI.ffiModel.touchMode != touch) {
        gFFI.ffiModel.toggleTouchMode();
      }
    });
    _inputModeRevision.value++;
    if (!desktop) {
      bind.mainSetLocalOption(key: kOptionTouchMode, value: touch ? 'Y' : 'N');
    }
    bind.mainSetLocalOption(key: _desktopInputOption, value: desktop ? 'Y' : 'N');
    if (desktop || touch) inputModel.setRelativeMouseMode(false);
    _pinchAnchor = null;
    _wheelZoom.reset();
    if (!desktop) _suspendDesktopInput();
    if (!desktop && !_showEdit) _physicalFocusNode.requestFocus();
    _focusRestorePending = true;
    _queueDesktopInputSync();
  }

  Widget _androidInputMenu() {
    return PopupMenuButton<_AndroidInputChoice>(
      tooltip: translate('Input mode'),
      icon: Icon(_desktopInput ? Icons.keyboard :
          (gFFI.ffiModel.touchMode ? Icons.touch_app : Icons.mouse),
          color: Colors.white),
      initialValue: _androidInputChoice,
      onOpened: () {
        _inputMenuOpen = true;
        _suspendDesktopInput();
      },
      onCanceled: _inputMenuClosed,
      onSelected: _selectAndroidInput,
      itemBuilder: (context) => [
        PopupMenuItem(value: _AndroidInputChoice.desktop,
            child: Text(translate('Keyboard and touchpad'))),
        PopupMenuItem(value: _AndroidInputChoice.touch,
            child: Text(translate('Touch mode'))),
        PopupMenuItem(value: _AndroidInputChoice.mouse,
            child: Text(translate('Screen mouse mode'))),
        const PopupMenuDivider(),
        CheckedPopupMenuItem(
          value: _AndroidInputChoice.keyboardCapture,
          enabled: _keyboardCaptureSupported && _desktopInput,
          checked: _keyboardCaptureOptIn,
          child: Text(translate(_keyboardCaptureSupported
              ? 'Capture system keyboard shortcuts'
              : 'System keyboard capture unavailable')),
        ),
        PopupMenuItem(value: _AndroidInputChoice.help,
            child: Text(translate('Gesture help'))),
        PopupMenuItem(value: _AndroidInputChoice.inputDiagnostics,
            child: Text(translate('Input state diagnostics'))),
      ],
    );
  }

  // For client side
  // When switching from other app to this app, try to sync clipboard.
  void trySyncClipboard() {
    gFFI.invokeMethod("try_sync_clipboard");
  }

  bool _shouldGateKeyboardForWayland() {
    if (!(isAndroid || isIOS)) return false;
    final pi = gFFI.ffiModel.pi;
    return pi.platform == kPeerPlatformLinux && pi.isWayland;
  }

  void _initWaylandKeyboardGateIfNeeded() {
    if (!mounted) return;
    if (_waylandKeyboardGateInitialized) return;
    if (!_shouldGateKeyboardForWayland()) return;

    _waylandKeyboardGateInitialized = true;

    final allowWaylandKeyboard =
        mainGetPeerBoolOptionSync(widget.id, kPeerOptionAllowWaylandKeyboard);
    if (!shouldShowWaylandKeyboardPrompt(
      connectionId: sessionId.toString(),
      isWaylandPeer: _shouldGateKeyboardForWayland(),
      allowWaylandKeyboardRemembered: allowWaylandKeyboard,
    )) {
      inputModel.keyboardInputAllowed = true;
      return;
    }

    inputModel.keyboardInputAllowed = false;

    // Ensure soft keyboard is not active before user confirms.
    _showEdit = false;
    gFFI.invokeMethod("enable_soft_keyboard", false);
    _mobileFocusNode.unfocus();
    _physicalFocusNode.requestFocus();
    setState(() {});
  }

  // to-do: It should be better to use transparent color instead of the bgColor.
  // But for now, the transparent color will cause the canvas to be white.
  // I'm sure that the white color is caused by the Overlay widget in BlockableOverlay.
  // But I don't know why and how to fix it.
  Widget emptyOverlay(Color bgColor) => BlockableOverlay(
        /// the Overlay key will be set with _blockableOverlayState in BlockableOverlay
        /// see override build() in [BlockableOverlay]
        state: _blockableOverlayState,
        underlying: Container(
          color: bgColor,
        ),
      );

  void onSoftKeyboardChanged(bool visible) {
    if (!mounted || _desktopDisposing) return;
    if (!visible) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: []);
      // [pi.version.isNotEmpty] -> check ready or not, avoid login without soft-keyboard
      if (gFFI.chatModel.chatWindowOverlayEntry == null &&
          gFFI.ffiModel.pi.version.isNotEmpty) {
        gFFI.invokeMethod("enable_soft_keyboard", false);
      }

      // Workaround for iOS: physical keyboard input fails after virtual keyboard is hidden
      // https://github.com/flutter/flutter/issues/39900
      // https://github.com/rustdesk/rustdesk/discussions/11843#discussioncomment-13499698 - Virtual keyboard issue
      if (isIOS) {
        _iosKeyboardWorkaroundTimer?.cancel();
        _iosKeyboardWorkaroundTimer = Timer(Duration(milliseconds: 100), () {
          if (!mounted || gFFI.chatModel.inputNode.hasFocus) return;
          _physicalFocusNode.unfocus();
          _iosKeyboardWorkaroundTimer = Timer(Duration(milliseconds: 50), () {
            if (!mounted || gFFI.chatModel.inputNode.hasFocus) return;
            _physicalFocusNode.requestFocus();
          });
        });
      }
    } else {
      _iosKeyboardWorkaroundTimer?.cancel();
      _iosKeyboardWorkaroundTimer = null;
      _timer?.cancel();
      _timer = Timer(kMobileDelaySoftKeyboardFocus, () {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual,
            overlays: SystemUiOverlay.values);
        _mobileFocusNode.requestFocus();
      });
    }
    // update for Scaffold
    setState(() {});
    if (visible) {
      _suspendDesktopInput();
    } else {
      _focusRestorePending = true;
    }
    _queueDesktopInputSync();
  }

  void _handleIOSSoftKeyboardInput(String newValue) {
    var oldValue = _value;
    _value = newValue;
    var i = newValue.length - 1;
    for (; i >= 0 && newValue[i] != '1'; --i) {}
    var j = oldValue.length - 1;
    for (; j >= 0 && oldValue[j] != '1'; --j) {}
    if (i < j) j = i;
    var subNewValue = newValue.substring(j + 1);
    var subOldValue = oldValue.substring(j + 1);

    // get common prefix of subNewValue and subOldValue
    var common = 0;
    for (;
        common < subOldValue.length &&
            common < subNewValue.length &&
            subNewValue[common] == subOldValue[common];
        ++common) {}

    // get newStr from subNewValue
    var newStr = "";
    if (subNewValue.length > common) {
      newStr = subNewValue.substring(common);
    }

    // Set the value to the old value and early return if is still composing. (1 && 2)
    // 1. The composing range is valid
    // 2. The new string is shorter than the composing range.
    if (_textController.value.isComposingRangeValid) {
      final composingLength = _textController.value.composing.end -
          _textController.value.composing.start;
      if (composingLength > newStr.length) {
        _value = oldValue;
        return;
      }
    }

    // Delete the different part in the old value.
    for (i = 0; i < subOldValue.length - common; ++i) {
      inputModel.inputKey('VK_BACK');
    }

    // Input the new string.
    if (newStr.length > 1) {
      bind.sessionInputString(sessionId: sessionId, value: newStr);
    } else {
      inputChar(newStr);
    }
  }

  void _handleNonIOSSoftKeyboardInput(String newValue) {
    var oldValue = _value;
    _value = newValue;
    if (oldValue.isNotEmpty &&
        newValue.isNotEmpty &&
        oldValue[0] == '1' &&
        newValue[0] != '1') {
      // clipboard
      oldValue = '';
    }
    // This length-only diff assumes the IME appends at the end. If an IME
    // leaves the caret inside paired punctuation, later insertions can replay
    // the closing symbol: "()" -> "(a)" sends ")" instead of "a". This is a
    // client text-diff issue, independent of the host keyboard layout.
    if (newValue.length == oldValue.length) {
      // ?
    } else if (newValue.length < oldValue.length) {
      final char = 'VK_BACK';
      inputModel.inputKey(char);
    } else {
      final content = newValue.substring(oldValue.length);
      if (content.length > 1) {
        if (oldValue != '' &&
            content.length == 2 &&
            (content == '""' ||
                content == '()' ||
                content == '[]' ||
                content == '<>' ||
                content == "{}" ||
                content == '”“' ||
                content == '《》' ||
                content == '（）' ||
                content == '【】')) {
          // can not only input content[0], because when input ], [ are also auo insert, which cause ] never be input
          bind.sessionInputString(sessionId: sessionId, value: content);
          _openKeyboardUnlocked();
          return;
        }
        bind.sessionInputString(sessionId: sessionId, value: content);
      } else {
        inputChar(content);
      }
    }
  }

  // handle mobile virtual keyboard
  void handleSoftKeyboardInput(String newValue) {
    if (!inputModel.keyboardInputAllowed) {
      return;
    }
    if (isIOS) {
      _handleIOSSoftKeyboardInput(newValue);
    } else {
      _handleNonIOSSoftKeyboardInput(newValue);
    }
  }

  void inputChar(String char) {
    if (!inputModel.keyboardInputAllowed) {
      return;
    }
    if (char == '\n') {
      char = 'VK_RETURN';
    } else if (char == ' ') {
      char = 'VK_SPACE';
    }
    inputModel.inputKey(char);
  }

  void openKeyboard() {
    final allowWaylandKeyboard =
        mainGetPeerBoolOptionSync(widget.id, kPeerOptionAllowWaylandKeyboard);
    if (shouldShowWaylandKeyboardPrompt(
      connectionId: sessionId.toString(),
      isWaylandPeer: _shouldGateKeyboardForWayland(),
      allowWaylandKeyboardRemembered: allowWaylandKeyboard,
    )) {
      inputModel.keyboardInputAllowed = false;
      showWaylandKeyboardInputWarningDialog(
        id: widget.id,
        connectionId: sessionId.toString(),
        ffi: gFFI,
        onEnable: () async {
          _openKeyboardUnlocked();
        },
      );
      return;
    }
    _openKeyboardUnlocked();
  }

  void _openKeyboardUnlocked() {
    inputModel.keyboardInputAllowed = true;
    gFFI.invokeMethod("enable_soft_keyboard", true);
    // destroy first, so that our _value trick can work
    _value = initText;
    _textController.text = _value;
    setState(() => _showEdit = false);
    _timer?.cancel();
    _timer = Timer(kMobileDelaySoftKeyboard, () {
      // show now, and sleep a while to requestFocus to
      // make sure edit ready, so that keyboard won't show/hide/show/hide happen
      setState(() => _showEdit = true);
      _timer?.cancel();
      _timer = Timer(kMobileDelaySoftKeyboardFocus, () {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual,
            overlays: SystemUiOverlay.values);
        _mobileFocusNode.requestFocus();
      });
    });
  }

  Widget _bottomWidget() => _showGestureHelp
      ? getGestureHelp()
      : (_showBar && gFFI.ffiModel.pi.displays.isNotEmpty
          ? getBottomAppBar()
          : Offstage());

  @override
  Widget build(BuildContext context) {
    if (!_sessionStarted) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final keyboardIsVisible =
        keyboardVisibilityController.isVisible && _showEdit;
    final showActionButton = !_showBar || keyboardIsVisible || _showGestureHelp;
    _queueDesktopInputSync();

    return WillPopScope(
      onWillPop: () async {
        clientClose(sessionId, gFFI);
        return false;
      },
      child: Scaffold(
          // workaround for https://github.com/rustdesk/rustdesk/issues/3131
          floatingActionButtonLocation: keyboardIsVisible
              ? FABLocation(FloatingActionButtonLocation.endFloat, 0, -35)
              : null,
          floatingActionButton: !showActionButton
              ? null
              : FloatingActionButton(
                  mini: !keyboardIsVisible,
                  child: Icon(
                    (keyboardIsVisible || _showGestureHelp)
                        ? Icons.expand_more
                        : Icons.expand_less,
                    color: Colors.white,
                  ),
                  backgroundColor: MyTheme.accent,
                  onPressed: () {
                    setState(() {
                      if (keyboardIsVisible) {
                        _showEdit = false;
                        gFFI.invokeMethod("enable_soft_keyboard", false);
                        _mobileFocusNode.unfocus();
                        _physicalFocusNode.requestFocus();
                      } else if (_showGestureHelp) {
                        _showGestureHelp = false;
                      } else {
                        _showBar = !_showBar;
                      }
                    });
                  }),
          bottomNavigationBar: Obx(() => Stack(
                alignment: Alignment.bottomCenter,
                children: [
                  gFFI.ffiModel.pi.isSet.isTrue &&
                          gFFI.ffiModel.waitForFirstImage.isTrue
                      ? emptyOverlay(MyTheme.canvasColor)
                      : () {
                          gFFI.ffiModel.tryShowAndroidActionsOverlay();
                          return Offstage();
                        }(),
                  _bottomWidget(),
                  gFFI.ffiModel.pi.isSet.isFalse
                      ? emptyOverlay(MyTheme.canvasColor)
                      : Offstage(),
                ],
              )),
          body: Obx(
            () => getRawPointerAndKeyBody(Overlay(
              initialEntries: [
                OverlayEntry(builder: (context) {
                  return Container(
                    color: kColorCanvas,
                    child: isWebDesktop
                        ? getBodyForDesktopWithListener()
                        : SafeArea(
                            child:
                                OrientationBuilder(builder: (ctx, orientation) {
                              if (_currentOrientation != orientation) {
                                Timer(const Duration(milliseconds: 200), () {
                                  gFFI.dialogManager
                                      .resetMobileActionsOverlay(ffi: gFFI);
                                  _currentOrientation = orientation;
                                  gFFI.canvasModel.updateViewStyle();
                                });
                              }
                              Widget mobileCanvas(int? revision) => Container(
                                key: revision == null ? null : ValueKey(revision),
                                color: MyTheme.canvasColor,
                                child: withKeyHelpTools(
                                    !isAndroid && inputModel.isPhysicalMouse.value
                                        ? getBodyForMobile()
                                        : RawTouchGestureDetectorRegion(
                                            child: getBodyForMobile(),
                                            ffi: gFFI,
                                            touchModeOverride: _desktopInput ? true : null,
                                          )),
                              );
                              return isAndroid
                                  ? Obx(() => mobileCanvas(_inputModeRevision.value))
                                  : mobileCanvas(null);
                            }),
                          ),
                  );
                })
              ],
            )),
          )),
    );
  }

  bool _handleLocalKeyEvent(KeyEvent event) => handleMobileLocalKeyEvent(event,
      remoteFocused: _physicalFocusNode.hasPrimaryFocus, inputModel: inputModel);

  Widget getRawPointerAndKeyBody(Widget child) {
    final ffiModel = Provider.of<FfiModel>(context);
    _queueDesktopInputSync();
    return RawPointerMouseRegion(
      cursor: mobileControlCursor(
           android: isAndroid,
           relativeMouse: inputModel.relativeMouseMode.value,
           keyboardEnabled: ffiModel.keyboard),
      inputModel: inputModel,
      onPointerDown: (evt) {
        if (evt.kind == PointerDeviceKind.mouse) {
          _restoreDesktopPointerFocus(evt.position);
        }
      },
      onPanZoomStart: (evt) => _restoreDesktopPointerFocus(evt.position),
      onPointerSignal: (evt) => _restoreDesktopPointerFocus(evt.position),
      // Disable RawKeyFocusScope before the connecting is established.
      // The "Delete" key on the soft keyboard may be grabbed when inputting the password dialog.
      child: gFFI.ffiModel.pi.isSet.isTrue
          ? RawKeyFocusScope(
              focusNode: _physicalFocusNode,
              inputModel: inputModel,
              child: child)
          : child,
    );
  }

  Widget getBottomAppBar() {
    final ffiModel = Provider.of<FfiModel>(context);
    return BottomAppBar(
      elevation: 10,
      color: MyTheme.accent,
      child: Row(
        mainAxisSize: MainAxisSize.max,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Row(
              children: <Widget>[
                    IconButton(
                      color: Colors.white,
                      icon: Icon(Icons.clear),
                      onPressed: () {
                        clientClose(sessionId, gFFI);
                      },
                    ),
                    if (bind.mainGetBuildinOption(
                            key: kOptionHideToolbarDisplaySettings) !=
                        'Y')
                      IconButton(
                        color: Colors.white,
                        icon: Icon(Icons.tv),
                        onPressed: () {
                          setState(() => _showEdit = false);
                          showOptions(context, widget.id, gFFI.dialogManager);
                        },
                      )
                  ] +
                  (isWebDesktop || ffiModel.viewOnly || !ffiModel.keyboard
                      ? []
                      : gFFI.ffiModel.isPeerAndroid
                          ? [
                              IconButton(
                                  color: Colors.white,
                                  icon: Icon(Icons.keyboard),
                                  onPressed: openKeyboard),
                              IconButton(
                                color: Colors.white,
                                icon: const Icon(Icons.build),
                                onPressed: () => gFFI.dialogManager
                                    .toggleMobileActionsOverlay(ffi: gFFI),
                              )
                            ]
                          : [
                              IconButton(
                                  color: Colors.white,
                                  icon: Icon(Icons.keyboard),
                                  onPressed: openKeyboard),
                              if (bind.mainGetBuildinOption(
                                      key: kOptionHideToolbarKeyboardSettings) !=
                                  'Y')
                                isAndroid
                                    ? _androidInputMenu()
                                    : IconButton(
                                        color: Colors.white,
                                        icon: Icon(gFFI.ffiModel.touchMode
                                            ? Icons.touch_app
                                            : Icons.mouse),
                                        onPressed: () => setState(
                                            () => _showGestureHelp = !_showGestureHelp),
                                      ),
                            ]) +
                  (isWeb
                      ? []
                      : <Widget>[
                          futureBuilder(
                              future: gFFI.invokeMethod(
                                  "get_value", "KEY_IS_SUPPORT_VOICE_CALL"),
                              hasData: (isSupportVoiceCall) => IconButton(
                                    color: Colors.white,
                                    icon: isAndroid && isSupportVoiceCall
                                        ? SvgPicture.asset('assets/chat.svg',
                                            colorFilter: ColorFilter.mode(
                                                Colors.white, BlendMode.srcIn))
                                        : Icon(Icons.message),
                                    onPressed: () =>
                                        isAndroid && isSupportVoiceCall
                                            ? showChatOptions(widget.id)
                                            : onPressedTextChat(widget.id),
                                  ))
                        ]) +
                  [
                    IconButton(
                      color: Colors.white,
                      icon: Icon(Icons.more_vert),
                      onPressed: () {
                        setState(() => _showEdit = false);
                        showActions(widget.id);
                      },
                    ),
                  ]),
          Obx(() => IconButton(
                color: Colors.white,
                icon: Icon(Icons.expand_more),
                onPressed: gFFI.ffiModel.waitForFirstImage.isTrue
                    ? null
                    : () {
                        setState(() => _showBar = !_showBar);
                      },
              )),
        ],
      ),
    );
  }

  bool get showCursorPaint =>
      !gFFI.ffiModel.isPeerAndroid &&
      !gFFI.canvasModel.cursorEmbedded &&
      !gFFI.inputModel.relativeMouseMode.value;

  // The key bar sits above the canvas, outside its gesture region: a touch on the bar must not
  // also reach the canvas recognizers, which would send it to the remote as a mouse event.
  // The cursor and the touch-mode virtual mouse stay above the bar, as they were inside the canvas
  // stack. The mouse-mode virtual mouse stays inside the region: see getBodyForMobile.
  Widget withKeyHelpTools(Widget body) => Stack(children: [
        Positioned.fill(child: body),
        Obx(() {
          final chatKeyboardRequested =
              gFFI.chatModel.softKeyboardRequested.value;
          return KeyHelpTools(
              keyboardIsVisible: keyboardVisibilityController.isVisible &&
                  (_showEdit || chatKeyboardRequested),
              showGestureHelp: _showGestureHelp);
        }),
        Obx(() {
          final physicalMouse = inputModel.isPhysicalMouse.value;
          final showRemoteCursor = ShowRemoteCursorState.find(widget.id).value;
          return paintMobileRemoteCursor(
                  canPaint: showCursorPaint,
                  android: isAndroid,
                  physicalMouse: physicalMouse,
                  showRemoteCursor: showRemoteCursor)
              ? CursorPaint(widget.id)
              : const SizedBox.shrink();
        }),
        if (gFFI.ffiModel.touchMode && !_desktopInput)
          FloatingMouse(
            ffi: gFFI,
          ),
      ]);

  Widget getBodyForMobile() {
    return Container(
        key: isAndroid ? _desktopCanvasKey : null,
        color: MyTheme.canvasColor,
        child: Stack(children: () {
          final paints = [
            ImagePaint(ffiModel: gFFI.ffiModel),
            Positioned(
              top: 10,
              right: 10,
              child: QualityMonitor(gFFI.qualityMonitorModel),
            ),
            SizedBox(
              width: 0,
              height: 0,
              child: !_showEdit
                  ? Container()
                  : TextFormField(
                      textInputAction: TextInputAction.newline,
                      autocorrect: false,
                      // Flutter 3.16.9 Android.
                      // `enableSuggestions` causes secure keyboard to be shown.
                      // https://github.com/flutter/flutter/issues/139143
                      // https://github.com/flutter/flutter/issues/146540
                      // enableSuggestions: false,
                      autofocus: true,
                      focusNode: _mobileFocusNode,
                      maxLines: null,
                      controller: _textController,
                      // trick way to make backspace work always
                      keyboardType: TextInputType.multiline,
                      // `onChanged` may be called depending on the input method if this widget is wrapped in
                      // `Focus(onKeyEvent: ..., child: ...)`
                      // For `Backspace` button in the soft keyboard:
                      // en/fr input method:
                      //      1. The button will not trigger `onKeyEvent` if the text field is not empty.
                      //      2. The button will trigger `onKeyEvent` if the text field is empty.
                      // ko/zh/ja input method: the button will trigger `onKeyEvent`
                      //                     and the event will not popup if `KeyEventResult.handled` is returned.
                      onChanged: handleSoftKeyboardInput,
                    ).workaroundFreezeLinuxMint(),
            ),
          ];
          // Holding a virtual button while another finger drags needs both pointers in the canvas
          // recognizers (isSpecialHoldDragActive), so these stay inside the gesture region.
          if (!gFFI.ffiModel.touchMode && !_desktopInput) {
            paints.add(FloatingMouseWidgets(
              ffi: gFFI,
            ));
          }
          return paints;
        }()));
  }

  Widget getBodyForDesktopWithListener() {
    final ffiModel = Provider.of<FfiModel>(context);
    var paints = <Widget>[ImagePaint(ffiModel: ffiModel)];
    if (showCursorPaint) {
      final cursor = bind.sessionGetToggleOptionSync(
          sessionId: sessionId, arg: 'show-remote-cursor');
      if (ffiModel.keyboard || cursor) {
        paints.add(CursorPaint(widget.id));
      }
    }
    return Container(
        color: MyTheme.canvasColor, child: Stack(children: paints));
  }

  List<TTextMenu> _getMobileActionMenus() {
    if (gFFI.ffiModel.pi.platform != kPeerPlatformAndroid ||
        !gFFI.ffiModel.keyboard) {
      return [];
    }
    final enabled = versionCmp(gFFI.ffiModel.pi.version, '1.2.7') >= 0;
    if (!enabled) return [];
    return [
      TTextMenu(
        child: Text(translate('Back')),
        onPressed: () => gFFI.inputModel.onMobileBack(),
      ),
      TTextMenu(
        child: Text(translate('Home')),
        onPressed: () => gFFI.inputModel.onMobileHome(),
      ),
      TTextMenu(
        child: Text(translate('Apps')),
        onPressed: () => gFFI.inputModel.onMobileApps(),
      ),
      TTextMenu(
        child: Text(translate('Volume up')),
        onPressed: () => gFFI.inputModel.onMobileVolumeUp(),
      ),
      TTextMenu(
        child: Text(translate('Volume down')),
        onPressed: () => gFFI.inputModel.onMobileVolumeDown(),
      ),
      TTextMenu(
        child: Text(translate('Power')),
        onPressed: () => gFFI.inputModel.onMobilePower(),
      ),
    ];
  }

  void showActions(String id) async {
    final size = MediaQuery.of(context).size;
    final x = 120.0;
    final y = size.height;
    final mobileActionMenus = _getMobileActionMenus();
    final menus = toolbarControls(context, id, gFFI);

    final List<PopupMenuEntry<int>> more = [
      ...mobileActionMenus
          .asMap()
          .entries
          .map((e) =>
              PopupMenuItem<int>(child: e.value.getChild(), value: e.key))
          .toList(),
      if (mobileActionMenus.isNotEmpty) PopupMenuDivider(),
      ...menus
          .asMap()
          .entries
          .map((e) => PopupMenuItem<int>(
              child: e.value.getChild(),
              value: e.key + mobileActionMenus.length))
          .toList(),
    ];
    () async {
      var index = await showMenu(
        context: context,
        position: RelativeRect.fromLTRB(x, y, x, y),
        items: more,
        elevation: 8,
      );
      if (index != null) {
        if (index < mobileActionMenus.length) {
          mobileActionMenus[index].onPressed?.call();
        } else if (index < mobileActionMenus.length + more.length) {
          menus[index - mobileActionMenus.length].onPressed?.call();
        }
      }
    }();
  }

  void _registerMobileChatShortcut() {
    if (!isMobile) return;
    gFFI.shortcutModel.register(kShortcutActionToggleChat,
        () => onPressedTextChat(widget.id, requestSoftKeyboard: false));
  }

  onPressedTextChat(String id, {bool requestSoftKeyboard = true}) {
    if (gFFI.chatModel.chatWindowOverlayEntry == null) {
      setState(() => _showEdit = false);
    }
    gFFI.chatModel.changeCurrentKey(MessageKey(id, ChatModel.clientModeID));
    gFFI.chatModel.toggleChatOverlay(requestSoftKeyboard: requestSoftKeyboard);
  }

  showChatOptions(String id) async {
    onPressVoiceCall() => bind.sessionRequestVoiceCall(sessionId: sessionId);
    onPressEndVoiceCall() => bind.sessionCloseVoiceCall(sessionId: sessionId);

    makeTextMenu(String label, Widget icon, VoidCallback onPressed,
            {TextStyle? labelStyle}) =>
        TTextMenu(
          child: Text(translate(label), style: labelStyle),
          trailingIcon: Transform.scale(
            scale: (isDesktop || isWebDesktop) ? 0.8 : 1,
            child: IgnorePointer(
              child: IconButton(
                onPressed: null,
                icon: icon,
              ),
            ),
          ),
          onPressed: onPressed,
        );

    final isInVoice = [
      VoiceCallStatus.waitingForResponse,
      VoiceCallStatus.connected
    ].contains(gFFI.chatModel.voiceCallStatus.value);
    if (!isInVoice &&
        bind.mainGetBuildinOption(key: kOptionHideToolbarVoiceCall) == 'Y') {
      onPressedTextChat(id);
      return;
    }
    final menus = [
      makeTextMenu('Text chat', Icon(Icons.message, color: MyTheme.accent),
          () => onPressedTextChat(widget.id)),
      isInVoice
          ? makeTextMenu(
              'End voice call',
              SvgPicture.asset(
                'assets/call_wait.svg',
                colorFilter:
                    ColorFilter.mode(Colors.redAccent, BlendMode.srcIn),
              ),
              onPressEndVoiceCall,
              labelStyle: TextStyle(color: Colors.redAccent))
          : makeTextMenu(
              'Voice call',
              SvgPicture.asset(
                'assets/call_wait.svg',
                colorFilter: ColorFilter.mode(MyTheme.accent, BlendMode.srcIn),
              ),
              onPressVoiceCall),
    ];

    final menuItems = menus
        .asMap()
        .entries
        .map((e) => PopupMenuItem<int>(child: e.value.getChild(), value: e.key))
        .toList();
    Future.delayed(Duration.zero, () async {
      final size = MediaQuery.of(context).size;
      final x = 120.0;
      final y = size.height;
      var index = await showMenu(
        context: context,
        position: RelativeRect.fromLTRB(x, y, x, y),
        items: menuItems,
        elevation: 8,
      );
      if (index != null && index < menus.length) {
        menus[index].onPressed?.call();
      }
    });
  }

  /// aka changeTouchMode
  BottomAppBar getGestureHelp() {
    if (_desktopInput) {
      return BottomAppBar(child: Padding(
        padding: const EdgeInsets.all(12),
        child: Text(translate('Scroll with two fingers. Pinch to zoom the canvas. Hold Ctrl while pinching to zoom on the remote computer.')),
      ));
    }
    return BottomAppBar(
        child: SingleChildScrollView(
            controller: ScrollController(),
            padding: EdgeInsets.symmetric(vertical: 10),
            child: GestureHelp(
              touchMode: gFFI.ffiModel.touchMode,
              onTouchModeChange: (t) {
                gFFI.ffiModel.toggleTouchMode();
                _inputModeRevision.value++;
                final v = gFFI.ffiModel.touchMode ? 'Y' : 'N';
                bind.mainSetLocalOption(key: kOptionTouchMode, value: v);
              },
              virtualMouseMode: gFFI.ffiModel.virtualMouseMode,
              inputModel: gFFI.inputModel,
            )));
  }

  // * Currently mobile does not enable map mode
  // void changePhysicalKeyboardInputMode() async {
  //   var current = await bind.sessionGetKeyboardMode(id: widget.id) ?? "legacy";
  //   gFFI.dialogManager.show((setState, close) {
  //     void setMode(String? v) async {
  //       await bind.sessionSetKeyboardMode(id: widget.id, value: v ?? "");
  //       setState(() => current = v ?? '');
  //       Future.delayed(Duration(milliseconds: 300), close);
  //     }
  //
  //     return CustomAlertDialog(
  //         title: Text(translate('Physical Keyboard Input Mode')),
  //         content: Column(mainAxisSize: MainAxisSize.min, children: [
  //           getRadio('Legacy mode', 'legacy', current, setMode),
  //           getRadio('Map mode', 'map', current, setMode),
  //         ]));
  //   }, clickMaskDismiss: true);
  // }
}

class KeyHelpTools extends StatefulWidget {
  final bool keyboardIsVisible;
  final bool showGestureHelp;

  /// need to show by external request, etc [keyboardIsVisible] or [changeTouchMode]
  bool get requestShow => keyboardIsVisible || showGestureHelp;

  KeyHelpTools(
      {required this.keyboardIsVisible, required this.showGestureHelp});

  @override
  State<KeyHelpTools> createState() => _KeyHelpToolsState();
}

class _KeyHelpToolsState extends State<KeyHelpTools> {
  var _more = true;
  var _fn = false;
  var _pin = false;
  final _keyboardVisibilityController = KeyboardVisibilityController();
  final _key = GlobalKey();

  InputModel get inputModel => gFFI.inputModel;

  Widget wrap(String text, void Function() onPressed,
      {bool? active, IconData? icon}) {
    return TextButton(
        style: TextButton.styleFrom(
          minimumSize: Size(0, 0),
          padding: EdgeInsets.symmetric(vertical: 10, horizontal: 9.75),
          //adds padding inside the button
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          //limits the touch area to the button area
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(5.0),
          ),
          backgroundColor: active == true ? MyTheme.accent80 : null,
        ),
        child: icon != null
            ? Icon(icon, size: 14, color: Colors.white)
            : Text(translate(text),
                style: TextStyle(color: Colors.white, fontSize: 11)),
        onPressed: onPressed);
  }

  _updateRect() {
    RenderObject? renderObject = _key.currentContext?.findRenderObject();
    if (renderObject == null) {
      return;
    }
    if (renderObject is RenderBox) {
      final size = renderObject.size;
      Offset pos = renderObject.localToGlobal(Offset.zero);
      gFFI.cursorModel.keyHelpToolsVisibilityChanged(
          Rect.fromLTWH(pos.dx, pos.dy, size.width, size.height),
          widget.keyboardIsVisible);
    }
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = HardwareKeyboard.instance;
    // Keep touch selections visible without physical modifiers opening the bar.
    final hasTouchModifier = (inputModel.ctrl && !keyboard.isControlPressed) ||
        (inputModel.alt && !keyboard.isAltPressed) ||
        (inputModel.shift && !keyboard.isShiftPressed) ||
        (inputModel.command && !keyboard.isMetaPressed);
    if (!_pin && !hasTouchModifier && !widget.requestShow) {
      gFFI.cursorModel
          .keyHelpToolsVisibilityChanged(null, widget.keyboardIsVisible);
      return Offstage();
    }
    final size = MediaQuery.of(context).size;

    final pi = gFFI.ffiModel.pi;
    final isMac = pi.platform == kPeerPlatformMacOS;
    final isWin = pi.platform == kPeerPlatformWindows;
    final isLinux = pi.platform == kPeerPlatformLinux;
    final modifiers = <Widget>[
      wrap('Ctrl ', () {
        setState(() => inputModel.ctrl = !inputModel.ctrl);
      }, active: inputModel.ctrl),
      wrap(' Alt ', () {
        setState(() => inputModel.alt = !inputModel.alt);
      }, active: inputModel.alt),
      wrap('Shift', () {
        setState(() => inputModel.shift = !inputModel.shift);
      }, active: inputModel.shift),
      wrap(isMac ? ' Cmd ' : ' Win ', () {
        setState(() => inputModel.command = !inputModel.command);
      }, active: inputModel.command),
    ];
    final keys = <Widget>[
      wrap(
          ' Fn ',
          () => setState(
                () {
                  _fn = !_fn;
                  if (_fn) {
                    _more = false;
                  }
                },
              ),
          active: _fn),
      wrap(
          '',
          () => setState(
                () => _pin = !_pin,
              ),
          active: _pin,
          icon: Icons.push_pin),
      wrap(
          ' ... ',
          () => setState(
                () {
                  _more = !_more;
                  if (_more) {
                    _fn = false;
                  }
                },
              ),
          active: _more),
    ];
    final fn = <Widget>[
      SizedBox(width: 9999),
    ];
    for (var i = 1; i <= 12; ++i) {
      final name = 'F$i';
      fn.add(wrap(name, () {
        inputModel.inputKey('VK_$name');
      }));
    }
    final more = <Widget>[
      SizedBox(width: 9999),
      wrap('Esc', () {
        inputModel.inputKey('VK_ESCAPE');
      }),
      wrap('Tab', () {
        inputModel.inputKey('VK_TAB');
      }),
      wrap('Home', () {
        inputModel.inputKey('VK_HOME');
      }),
      wrap('End', () {
        inputModel.inputKey('VK_END');
      }),
      wrap('Ins', () {
        inputModel.inputKey('VK_INSERT');
      }),
      wrap('Del', () {
        inputModel.inputKey('VK_DELETE');
      }),
      wrap('PgUp', () {
        inputModel.inputKey('VK_PRIOR');
      }),
      wrap('PgDn', () {
        inputModel.inputKey('VK_NEXT');
      }),
      // to-do: support PrtScr on Mac
      if (isWin || isLinux)
        wrap('PrtScr', () {
          inputModel.inputKey('VK_SNAPSHOT');
        }),
      if (isWin || isLinux)
        wrap('ScrollLock', () {
          inputModel.inputKey('VK_SCROLL');
        }),
      if (isWin || isLinux)
        wrap('Pause', () {
          inputModel.inputKey('VK_PAUSE');
        }),
      if (isWin || isLinux)
        // Maybe it's better to call it "Menu"
        // https://en.wikipedia.org/wiki/Menu_key
        wrap('Menu', () {
          inputModel.inputKey('Apps');
        }),
      wrap('Enter', () {
        inputModel.inputKey('VK_ENTER');
      }),
      SizedBox(width: 9999),
      wrap('', () {
        inputModel.inputKey('VK_LEFT');
      }, icon: Icons.keyboard_arrow_left),
      wrap('', () {
        inputModel.inputKey('VK_UP');
      }, icon: Icons.keyboard_arrow_up),
      wrap('', () {
        inputModel.inputKey('VK_DOWN');
      }, icon: Icons.keyboard_arrow_down),
      wrap('', () {
        inputModel.inputKey('VK_RIGHT');
      }, icon: Icons.keyboard_arrow_right),
      wrap(isMac ? 'Cmd+C' : 'Ctrl+C', () {
        sendPrompt(isMac, 'VK_C');
      }),
      wrap(isMac ? 'Cmd+V' : 'Ctrl+V', () {
        sendPrompt(isMac, 'VK_V');
      }),
      wrap(isMac ? 'Cmd+S' : 'Ctrl+S', () {
        sendPrompt(isMac, 'VK_S');
      }),
    ];
    final space = size.width > 320 ? 4.0 : 2.0;
    // 500 ms is long enough for this widget to be built!
    Future.delayed(Duration(milliseconds: 500), () {
      _updateRect();
    });
    return Container(
        key: _key,
        color: Color(0xAA000000),
        padding: EdgeInsets.only(
            top: _keyboardVisibilityController.isVisible ? 24 : 4, bottom: 8),
        child: Wrap(
          spacing: space,
          runSpacing: space,
          children: <Widget>[SizedBox(width: 9999)] +
              modifiers +
              keys +
              (_fn ? fn : []) +
              (_more ? more : []),
        ));
  }
}

class ImagePaint extends StatelessWidget {
  final FfiModel ffiModel;
  ImagePaint({Key? key, required this.ffiModel}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final m = Provider.of<ImageModel>(context);
    final c = Provider.of<CanvasModel>(context);
    var s = c.scale;
    if (ffiModel.isPeerLinux) {
      final displays = ffiModel.pi.getCurDisplays();
      if (displays.isNotEmpty) {
        s = s / displays[0].scale;
      }
    }
    final adjust = c.getAdjustY();
    return CustomPaint(
      painter: ImagePainter(
          image: m.image, x: c.x / s, y: (c.y + adjust) / s, scale: s),
    );
  }
}

class CursorPaint extends StatelessWidget {
  late final String id;
  CursorPaint(this.id);

  @override
  Widget build(BuildContext context) {
    final m = Provider.of<CursorModel>(context);
    final c = Provider.of<CanvasModel>(context);
    final ffiModel = Provider.of<FfiModel>(context);
    final s = c.scale;
    double hotx = m.hotx;
    double hoty = m.hoty;
    var image = m.image;
    if (image == null) {
      if (preDefaultCursor.image != null) {
        image = preDefaultCursor.image;
        hotx = preDefaultCursor.image!.width / 2;
        hoty = preDefaultCursor.image!.height / 2;
      }
    }
    if (preForbiddenCursor.image != null &&
        !ffiModel.viewOnly &&
        !ffiModel.keyboard &&
        !ShowRemoteCursorState.find(id).value) {
      image = preForbiddenCursor.image;
      hotx = preForbiddenCursor.image!.width / 2;
      hoty = preForbiddenCursor.image!.height / 2;
    }
    if (image == null) {
      return Offstage();
    }

    final minSize = 12.0;
    double mins =
        minSize / (image.width > image.height ? image.width : image.height);
    double factor = 1.0;
    if (s < mins) {
      factor = s / mins;
    }
    final s2 = s < mins ? mins : s;
    final adjust = c.getAdjustY();
    return CustomPaint(
      painter: ImagePainter(
          image: image,
          x: (m.x - hotx) * factor + c.x / s2,
          y: (m.y - hoty) * factor + (c.y + adjust) / s2,
          scale: s2),
    );
  }
}

void showOptions(
    BuildContext context, String id, OverlayDialogManager dialogManager) async {
  var displays = <Widget>[];
  final pi = gFFI.ffiModel.pi;
  final image = gFFI.ffiModel.getConnectionImageText();
  if (image != null) {
    displays.add(Padding(padding: const EdgeInsets.only(top: 8), child: image));
  }
  final privacyModeState = PrivacyModeState.find(id);
  if (pi.displays.length > 1 &&
      pi.currentDisplay != kAllDisplayValue &&
      (privacyModeState.isEmpty ||
          allowDisplaySwitchInPrivacyMode(pi, privacyModeState.value))) {
    final cur = pi.currentDisplay;
    final children = <Widget>[];
    final isDarkTheme = MyTheme.currentThemeMode() == ThemeMode.dark;
    final numColorSelected = Colors.white;
    final numColorUnselected = isDarkTheme ? Colors.grey : Colors.black87;
    // We can't use `Theme.of(context).primaryColor` here, the color is:
    // - light theme: 0xff2196f3 (Colors.blue)
    // - dark theme: 0xff212121 (the canvas color?)
    final numBgSelected =
        Theme.of(context).colorScheme.primary.withOpacity(0.6);
    for (var i = 0; i < pi.displays.length; ++i) {
      children.add(InkWell(
          onTap: () {
            if (i == cur) return;
            openMonitorInTheSameTab(i, gFFI, pi);
            gFFI.dialogManager.dismissAll();
          },
          child: Ink(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                  border: Border.all(color: Theme.of(context).hintColor),
                  borderRadius: BorderRadius.circular(2),
                  color: i == cur ? numBgSelected : null),
              child: Center(
                  child: Text((i + 1).toString(),
                      style: TextStyle(
                          color:
                              i == cur ? numColorSelected : numColorUnselected,
                          fontWeight: FontWeight.bold))))));
    }
    displays.add(Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          children: children,
        )));
  }
  if (displays.isNotEmpty) {
    displays.add(const Divider(color: MyTheme.border));
  }

  List<TRadioMenu<String>> viewStyleRadios =
      await toolbarViewStyle(context, id, gFFI);
  List<TRadioMenu<String>> imageQualityRadios =
      await toolbarImageQuality(context, id, gFFI);
  List<TRadioMenu<String>> codecRadios = await toolbarCodec(context, id, gFFI);
  List<TToggleMenu> cursorToggles = await toolbarCursor(context, id, gFFI);
  List<TToggleMenu> displayToggles =
      await toolbarDisplayToggle(context, id, gFFI);
  if (isMobile) {
    displayToggles.insert(
        0,
        TToggleMenu(
            child: Text(translate('Lock canvas')),
            value: gFFI.canvasModel.locked,
            onChanged: (value) => gFFI.canvasModel.setLocked(value == true)));
  }

  List<TToggleMenu> privacyModeList = [];
  if ((gFFI.ffiModel.pi.features.privacyMode && gFFI.ffiModel.keyboard) ||
      privacyModeState.isNotEmpty) {
    privacyModeList = toolbarPrivacyMode(privacyModeState, context, id, gFFI);
    if (privacyModeList.length == 1) {
      displayToggles.add(privacyModeList[0]);
    }
  }

  dialogManager.show((setState, close, context) {
    var viewStyle =
        (viewStyleRadios.isNotEmpty ? viewStyleRadios[0].groupValue : '').obs;
    var imageQuality =
        (imageQualityRadios.isNotEmpty ? imageQualityRadios[0].groupValue : '')
            .obs;
    var codec = (codecRadios.isNotEmpty ? codecRadios[0].groupValue : '').obs;
    final radios = [
      for (var e in viewStyleRadios)
        Obx(() => getRadio<String>(
            e.child,
            e.value,
            viewStyle.value,
            e.onChanged != null
                ? (v) {
                    e.onChanged?.call(v);
                    if (v != null) viewStyle.value = v;
                  }
                : null)),
      // Show custom scale controls when custom view style is selected
      Obx(() => viewStyle.value == kRemoteViewStyleCustom
          ? MobileCustomScaleControls(ffi: gFFI)
          : const SizedBox.shrink()),
      const Divider(color: MyTheme.border),
      for (var e in imageQualityRadios)
        Obx(() => getRadio<String>(
            e.child,
            e.value,
            imageQuality.value,
            e.onChanged != null
                ? (v) {
                    e.onChanged?.call(v);
                    if (v != null) imageQuality.value = v;
                  }
                : null)),
      const Divider(color: MyTheme.border),
      for (var e in codecRadios)
        Obx(() => getRadio<String>(
            e.child,
            e.value,
            codec.value,
            e.onChanged != null
                ? (v) {
                    e.onChanged?.call(v);
                    if (v != null) codec.value = v;
                  }
                : null)),
      if (codecRadios.isNotEmpty) const Divider(color: MyTheme.border),
    ];
    final rxCursorToggleValues = cursorToggles.map((e) => e.value.obs).toList();
    final cursorTogglesList = cursorToggles
        .asMap()
        .entries
        .map((e) => Obx(() => CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            value: rxCursorToggleValues[e.key].value,
            onChanged: e.value.onChanged != null
                ? (v) {
                    e.value.onChanged?.call(v);
                    if (v != null) rxCursorToggleValues[e.key].value = v;
                  }
                : null,
            title: e.value.child)))
        .toList();

    final rxToggleValues = displayToggles.map((e) => e.value.obs).toList();
    final displayTogglesList = displayToggles
        .asMap()
        .entries
        .map((e) => Obx(() => CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            value: rxToggleValues[e.key].value,
            onChanged: e.value.onChanged != null
                ? (v) {
                    e.value.onChanged?.call(v);
                    if (v != null) rxToggleValues[e.key].value = v;
                  }
                : null,
            title: e.value.child)))
        .toList();
    final toggles = [
      ...cursorTogglesList,
      if (cursorToggles.isNotEmpty) const Divider(color: MyTheme.border),
      ...displayTogglesList,
    ];

    Widget privacyModeWidget = Offstage();
    if (privacyModeList.length > 1) {
      privacyModeWidget = ListTile(
        contentPadding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        title: Text(translate('Privacy mode')),
        onTap: () => setPrivacyModeDialog(
            dialogManager, privacyModeList, privacyModeState),
      );
    }

    var popupDialogMenus = List<Widget>.empty(growable: true);
    final resolution = getResolutionMenu(gFFI, id);
    if (resolution != null) {
      popupDialogMenus.add(ListTile(
        contentPadding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        title: resolution.child,
        onTap: () {
          close();
          resolution.onPressed?.call();
        },
      ));
    }
    final virtualDisplayMenu = getVirtualDisplayMenu(gFFI, id);
    if (virtualDisplayMenu != null) {
      popupDialogMenus.add(ListTile(
        contentPadding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        title: virtualDisplayMenu.child,
        onTap: () {
          close();
          virtualDisplayMenu.onPressed?.call();
        },
      ));
    }
    if (popupDialogMenus.isNotEmpty) {
      popupDialogMenus.add(const Divider(color: MyTheme.border));
    }

    return CustomAlertDialog(
      content: Column(
          mainAxisSize: MainAxisSize.min,
          children: displays +
              radios +
              popupDialogMenus +
              toggles +
              [privacyModeWidget]),
    );
  }, clickMaskDismiss: true, backDismiss: true).then((value) {
    _disableAndroidSoftKeyboard();
  });
}

TTextMenu? getVirtualDisplayMenu(FFI ffi, String id) {
  if (!showVirtualDisplayMenu(ffi)) {
    return null;
  }
  return TTextMenu(
    child: Text(translate("Virtual display")),
    onPressed: () {
      ffi.dialogManager.show((setState, close, context) {
        final children = getVirtualDisplayMenuChildren(ffi, id, close);
        return CustomAlertDialog(
          title: Text(translate('Virtual display')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: children,
          ),
        );
      }, clickMaskDismiss: true, backDismiss: true).then((value) {
        _disableAndroidSoftKeyboard();
      });
    },
  );
}

TTextMenu? getResolutionMenu(FFI ffi, String id) {
  final ffiModel = ffi.ffiModel;
  final pi = ffiModel.pi;
  final resolutions = pi.resolutions;
  final display = pi.tryGetDisplayIfNotAllDisplay(display: pi.currentDisplay);

  final visible =
      ffiModel.keyboard && (resolutions.length > 1) && display != null;
  if (!visible) return null;

  return TTextMenu(
    child: Text(translate("Resolution")),
    onPressed: () {
      ffi.dialogManager.show((setState, close, context) {
        final children = resolutions
            .map((e) => getRadio<String>(
                  Text('${e.width}x${e.height}'),
                  '${e.width}x${e.height}',
                  '${display.width}x${display.height}',
                  (value) {
                    close();
                    bind.sessionChangeResolution(
                      sessionId: ffi.sessionId,
                      display: pi.currentDisplay,
                      width: e.width,
                      height: e.height,
                    );
                  },
                ))
            .toList();
        return CustomAlertDialog(
          title: Text(translate('Resolution')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: children,
          ),
        );
      }, clickMaskDismiss: true, backDismiss: true).then((value) {
        _disableAndroidSoftKeyboard();
      });
    },
  );
}

void sendPrompt(bool isMac, String key) {
  final old = isMac ? gFFI.inputModel.command : gFFI.inputModel.ctrl;
  if (isMac) {
    gFFI.inputModel.command = true;
  } else {
    gFFI.inputModel.ctrl = true;
  }
  gFFI.inputModel.inputKey(key);
  if (isMac) {
    gFFI.inputModel.command = old;
  } else {
    gFFI.inputModel.ctrl = old;
  }
}

class FABLocation extends FloatingActionButtonLocation {
  FloatingActionButtonLocation location;
  double offsetX;
  double offsetY;
  FABLocation(this.location, this.offsetX, this.offsetY);

  @override
  Offset getOffset(ScaffoldPrelayoutGeometry scaffoldGeometry) {
    final offset = location.getOffset(scaffoldGeometry);
    return Offset(offset.dx + offsetX, offset.dy + offsetY);
  }
}
