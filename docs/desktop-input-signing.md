# Permanent Android signing — Controller Only

This preparation branch is based on the verified Alpha 3 commit. It does not publish an APK. Only pushes to `experiment/controller-only-signed` can start the signed workflow. The Alpha 2 and Alpha 3 branches remain intact.

## One-time key setup (repository owner)

Generate the key on your own computer, keep the keystore and its password backed up securely, and add them directly to GitHub. Do not send the key, Base64 keystore or password through chat, upload them to artifacts, or commit them to Git. Base64 is just an encoding, not encryption.

On Windows, open PowerShell with a JDK installed (`Get-Command keytool` should work). If needed, use the `keytool.exe` bundled with Android Studio or install a JDK. Run:

```powershell
$key = Join-Path $env:USERPROFILE "rustdesk-controller-signing.p12"
if (Test-Path $key) { throw "Keystore already exists. Keep it; do not generate a replacement." }
keytool -genkeypair -v -keystore $key -storetype PKCS12 -alias rustdesk-controller -keyalg RSA -keysize 3072 -validity 10000 -dname "CN=RustDesk Controller Only"
if ($LASTEXITCODE -ne 0) { throw "Key generation failed." }
```

Choose a strong unique ASCII password when prompted, and store it in a password manager. PKCS12 uses the same password for the key and keystore. Keep a second private backup of the keystore; GitHub does not provide a way to read a saved secret back.

In GitHub, open [repository environments](https://github.com/AlanWakes/rustdesk/settings/environments), create an environment named `android-signing` and restrict deployment to the branch `experiment/controller-only-signed` using **Selected branches and tags**. Do not enable tag access. The workflow also has a repository and branch check. Add these entries to that environment:

| Type | Name | Value |
|---|---|---|
| Secret | `RUSTDESK_SIGNING_KEYSTORE_B64` | Base64 of the PKCS12 keystore |
| Secret | `RUSTDESK_SIGNING_PASSWORD` | Keystore password |
| Variable | `RUSTDESK_SIGNING_CERT_SHA256` | SHA-256 fingerprint of the public certificate (64 hex digits, colons optional) |

To copy the encoded keystore without printing it:

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes($key)) | Set-Clipboard
```

Paste it directly into the keystore secret in GitHub, then replace the clipboard contents. Add the password secret directly. To copy the public certificate fingerprint:

```powershell
$cert = Join-Path $env:TEMP "rustdesk-controller-public-cert.cer"
keytool -exportcert -keystore $key -storetype PKCS12 -alias rustdesk-controller -file $cert
if ($LASTEXITCODE -ne 0) { throw "Certificate export failed." }
(Get-FileHash -Path $cert -Algorithm SHA256).Hash | Set-Clipboard
Remove-Item $cert
```

Paste this into the environment variable. The certificate hash is public; it is not the private signing key. Keep it unchanged unless deliberately migrating keys.

## Build and verification

The version job selects Android versionName `1.5.5-alpha3` and base build number `70 + GITHUB_RUN_NUMBER` (above the old 73). Flutter adds 2000 to the ARM64 split APK, so its actual manifest versionCode is `2070 + GITHUB_RUN_NUMBER`. The verification and artifact label use the actual manifest code. The signed workflow stays at the same path so new runs increment the code; a rerun of an existing run retains its version code. Increase the ALPHA value for the next alpha release. The Android package name is unchanged.

The compile job uses its temporary debug certificate solely for an intermediate APK. It cannot access the permanent keystore or password. A separate clean runner downloads the intermediate, checks the package/version/architecture, rejects debuggable APKs and forbidden Android host components, and only then signs with the keystore using Android SDK apksigner. The keystore is created with restricted permissions in runner temporary storage and deleted at exit. The sign job checks that the output has exactly one signer matching the pinned public fingerprint and a valid APK signature, unchanged manifest, correct version and package. It publishes only the verified final artifact with SHA-256 checksums and public signing information. The temporary intermediate artifact is marked **do not install** and expires after one day. The one-time recovery retry after `1abdb6ad81c8ed741fc165acc92bc19e6290bd3d` may reuse run 51925074291's already-built APK (actual versionCode 2074), with a pinned artifact ID and SHA-256. It skips recompilation only on that exact push; subsequent pushes compile normally.

GitHub environment configuration requires the repository owner's manual action. This preparation branch is intentionally not a build trigger; once all three entries exist, push a commit to the signed branch to start the first production-signature experimental build.

## Migration

Because previous Alpha builds had runner-specific debug signatures, uninstall the existing experimental app once before installing the first permanent-signature version. Back up or write down experimental app settings, server details and favorites beforehand. The official RustDesk app has a different package ID and need not be removed. After this transition, later signed builds can be installed as normal updates, subject to Android's installation verification. Do not disable Play Protect.

Do not generate a new key for each alpha: maintaining that same private key and certificate is essential for upgrades. If a keystore is lost, its public fingerprint cannot reconstruct the private key.
