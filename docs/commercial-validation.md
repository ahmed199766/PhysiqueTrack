# Commercial 1.2 validation and release notes

## Protect existing app

Base this development branch on the source for free build 113. Do not cancel, replace or submit that version, merge this branch, or submit the commercial version. A successful TestFlight upload is not a review submission and is not proof of production StoreKit availability.

## Simulator

Run `bash ci/validate-commercial.sh` on a Mac with Xcode 26.6 and a compatible iOS simulator, or manually select `commercial-validation` in Codemagic. Do not use the signed workflow to develop and debug simulator tests. The tests use a local StoreKit fixture (not App Store Connect, not Sandbox, not a paywall bypass). The fixture is a test-target resource, not an app resource. Do not copy it into the signed target. xcodebuild logs and legitimate captured paywall UI attachments live in `qa-output/`.

Tests cover product discovery, recognized plan types, monthly purchase, renewal and expiration, yearly purchase, lifetime precedence, re-reading a current entitlement, and refund fallback. UI tests open and close the paywall in English and capture the actual paywall in English and Arabic. Local checks are not proof of successful payment restoration on Apple servers, true device camera behaviour, or submission readiness.

## TestFlight and owner gates

- Upgrade over free 1.1.0 on a physical device with a sample history. Check saved photos, measurements, encrypted backups, Face ID lock, timers, same-angle alignment and audio, restore of an older backup, and access after losing Pro. Do not use personal data for review screenshots.
- Run genuine StoreKit Sandbox cases: all three products (separate accounts when necessary), cancellation, pending approval, decline, offline/reconnect, grace and billing retry, renewal, refund, restoration, and switching to Lifetime without assuming an active subscription is cancelled.
- On device, exercise video preview/export/cancel/share, image comparisons, PDF RTL previews, dynamic type, VoiceOver, smaller displays, dark/light, and deletion of temporary files after closing plus after restart. Verify sharing is explicit and no originals changed.
- Verify availability, local prices, review screenshots and metadata in App Store Connect for the existing product IDs. Resolve subscription territories and test the unlocked features before attaching these existing products to the commercial version. Do not imply simulator fixture prices represent live availability.
- Reconfirm build number, signing, App Store Connect processing, and consent to submit before any public App Review action. Apply the StoreKit terms link and privacy language in the listing as appropriate.
