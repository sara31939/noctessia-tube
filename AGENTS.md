# Repository Guidelines

## Tweak development

Noctessia Tube extends YouTube for iOS. Keep player hooks in `YTLite.x` and settings controls in `Settings.x`. When adding a preference, trace an existing toggle through the settings screen, `YTLUserDefaults`, and the hook that reads it. Use the same preference key throughout. Check `YouTubeHeaders.h` for existing YouTube declarations before adding a selector. Keep the YouTube version checks around the compatibility hooks in `CommentReplies/`.

Keep media selection and download helpers in `Utils/YTLMediaFeatures.m`. Declare helpers shared with the hooks in `Utils/YTLMediaFeatures.h`. The Makefile picks up root-level Logos files and Objective-C implementations under `Utils/` automatically. It includes the comment reply tweak by its explicit path.

## Building packages

With Theos configured and the iPhone SDK installed, run `make package DEBUG=0 FINALPACKAGE=1` from the repository root. The Makefile targets arm64 and sets the minimum iOS version to 13.0. Preserve the component license files copied into the Debian package during staging. Build the macOS companion app with `bash MacBuilder/build-app.sh` and find its output in `MacBuilder/dist/`.

## Verifying changes

For media changes, use the compile and run commands for `test-media-properties.m` in `.github/workflows/build.yml` on macOS. For changes to the on-device IPA builder, run `python3 scripts/test_build_ios.py`. When testing installation on a device, start with a fresh, unencrypted arm64 YouTube IPA. Record the base YouTube version when reporting playback or compatibility issues so another contributor can repeat the check.
