# Releasing Paneshift

## Where things live

| What | Where |
|---|---|
| Source code (private) | this folder |
| Website | `public/docs/` → <https://lmai5.github.io/paneshift/> (GitHub Pages) |
| Downloads | <https://github.com/lmai5/paneshift/releases> (`public/` is that repo's checkout) |
| Payments, license keys | Lemon Squeezy |

The app's **Buy** button opens the website's `#buy` section, so the checkout link can change without an app update.

## One-time setup (owner)

1. **Lemon Squeezy store and product**
   - Create a store at <https://lemonsqueezy.com> and complete identity and payout setup.
   - Add a product "Paneshift", price **$1.99**, one-time payment, with **License keys** on
     (activation limit e.g. 3 Macs, no expiry). Attach `Paneshift.zip` as the product file.
2. **Open sales**: paste the checkout link into `CHECKOUT_URL` in `public/docs/index.html`, then
   commit and push `public/`.
3. **Optional, next release**: set `productID` in `Sources/Paneshift/Licensing.swift` so keys for other
   products are refused.

Fees: Lemon Squeezy keeps 5% + $0.50 per sale, so a $1.99 sale nets about $1.39.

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
4. Replace the product file in Lemon Squeezy with the new zip.

## Notes

- Dev builds (`./build.sh`, Apple Development certificate) and release builds (Developer ID) have
  different signatures, so macOS keeps separate Accessibility / Screen Recording grants for each.
  Use `Scripts/uninstall.sh` to reset before testing the release build's first-run flow.
- No Mac App Store: the app needs Accessibility control of other apps and private APIs, which the
  App Store sandbox doesn't allow.
- Requires macOS 14 or later.
