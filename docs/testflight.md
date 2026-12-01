# TestFlight uploads

Every push to `main` builds Moodroll, signs it, uploads it to App Store Connect and waits until it shows up in
TestFlight. It never submits for App Review or releases publicly. Until the secrets below exist, the upload job is
skipped with a notice.

## One-time setup (account owner)

1. **Add five repository secrets** at https://github.com/jxmils/Moodroll/settings/secrets/actions.
   They are the same values Dotlings uses (same Apple team, API key and distribution certificate):

   | Secret | Value |
   | --- | --- |
   | `APP_STORE_CONNECT_KEY_ID` | Key ID of the team App Store Connect API key |
   | `APP_STORE_CONNECT_ISSUER_ID` | Issuer ID shown above the keys list in App Store Connect |
   | `APP_STORE_CONNECT_PRIVATE_KEY` | The whole `.p8` file, BEGIN/END lines included |
   | `BUILD_CERTIFICATE_BASE64` | Base64 of the Apple Distribution `.p12` (certificate + private key) |
   | `P12_PASSWORD` | The `.p12` password |

   A helper on the signing drive copies each one to the clipboard in turn without printing it.

2. **Push or run the workflow** (Actions → Build Moodroll → Run workflow). The first run registers the App ID
   `com.jasonmiller.Moodroll` and creates its App Store provisioning profile with the existing certificate.
   This needs an API key with the **Admin** or **App Manager** role. With a Developer-role key, create an App Store
   profile for `com.jasonmiller.Moodroll` by hand and add it as a sixth secret, `APP_PROVISION_PROFILE_BASE64`
   (`base64 -i Moodroll_App_Store.mobileprovision | pbcopy`).

3. **Create the app record once**, when the run asks for it: App Store Connect → Apps → + → New App →
   iOS, name **Moodroll**, bundle ID **com.jasonmiller.Moodroll**, SKU **moodroll**. Apple's API cannot do this step.
   Then run the workflow again.

## Each upload

The job installs the credentials in a temporary keychain, picks a build number above every existing one, signs
and verifies the archive, exports and uploads it, and polls Apple for up to 20 minutes until processing is
`VALID`. Credentials are removed from the runner even when a step fails, and nothing secret is uploaded as an
artifact. The outcome is also pushed to the `release-results` branch (`STATUS.txt`, receipt, log tails).

Then add testers in App Store Connect → TestFlight.
