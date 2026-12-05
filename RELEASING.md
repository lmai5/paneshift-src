# Releasing Paneshift

## Where things live

| What | Where |
|---|---|
| Source code (private) | this folder |
| Website | `public/docs/` → <https://lmai5.github.io/paneshift/> (GitHub Pages) |
| Downloads | <https://github.com/lmai5/paneshift/releases> (`public/` is that repo's checkout) |
| Donations | Ko-fi |

Paneshift is free. The app's **Support Paneshift…** menu item opens the website's `#support` section,
so the donation link can change without an app update.

## One-time setup (owner): donations

1. Create a Ko-fi page at <https://ko-fi.com> and connect PayPal and/or Stripe for payouts.
2. Paste the page link (e.g. `https://ko-fi.com/yourname`) into `KOFI_URL` in `public/docs/index.html`.
   Until it's set, the support section and its button stay hidden.
3. Put the same username in `public/.github/FUNDING.yml` (`ko_fi: yourname`) for GitHub's Sponsor button.
4. Commit and push `public/`.

Fees: Ko-fi takes 0% on one-off donations; PayPal/Stripe processing fees still apply.

## Each release

1. Bump `CFBundleShortVersionString` (and `CFBundleVersion`) in `Resources/Info.plist`.
2. Run `Scripts/release.sh`: universal archive, Developer ID signing via the Xcode account (team
   `FK934N379W`), notarization, stapling, Gatekeeper check, and `build/release/Paneshift-<version>.zip`.
3. Publish (the stable `Paneshift.zip` name keeps the website's "latest" download link working):
   ```bash
   cp build/release/Paneshift-X.Y.zip build/release/Paneshift.zip
   cd public && gh release create vX.Y ../build/release/Paneshift.zip ../build/release/Paneshift-X.Y.zip \
       --title "Paneshift X.Y" --notes "…"
   ```

## Notes

- If `release.sh` fails with "PLA Update available", "No signing certificate Developer ID Application"
  or "403 … required agreement is missing", Apple has new terms: the account holder accepts them at
  <https://appstoreconnect.apple.com/business> (Agreements must all say Active), then rerun.
- Notarization uploads to Apple; a sandboxed shell fails here with "NWPOSIXError error 1". Run it with
  network access.

- Dev builds (`./build.sh`, Apple Development certificate) and release builds (Developer ID) have
  different signatures, so macOS keeps separate Accessibility / Screen Recording grants for each.
  Use `Scripts/uninstall.sh` to reset before testing the release build's first-run flow.
- No Mac App Store: the app needs Accessibility control of other apps and private APIs, which the
  App Store sandbox doesn't allow.
- Requires macOS 14 or later.
