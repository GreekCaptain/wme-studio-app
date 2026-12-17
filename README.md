# WME Studio for iPhone and iPad

The Waze Map Editor in an app, with WME Studio built in. No userscript add-on needed: the app downloads Studio,
gives it what a userscript manager would (saved settings, requests to other sites, its data files) and opens the
editor full screen.

## Using the app

- **Shake the phone** (or press and hold with **three fingers**) for the app's menu: reload the editor, check for a
  newer Studio, Studio's own menu items, the Studio file address, or open the editor without Studio.
- **WME Studio comes with the app** (put in while it is built). **Studio file address** in the menu swaps it for
  another one, such as a tester's own **beta install link**; leave it empty to go back to the one in the app.
- A newer Studio is downloaded in the background; a blue button at the bottom says when it's ready.
- **Signing in** uses the app's own page: your username and password go into Waze's sign-in page behind it.
  **Continue with Google** opens Google in a sheet inside the app; it closes by itself once you are signed in.

## Building (no Mac needed)

GitHub builds the app on its Mac machines.

- **Check the app builds** runs by itself on every change.
- **Send to TestFlight** signs the app and uploads it to TestFlight. Run it from the **Actions** tab.

### One-time setup

1. **Bundle ID**: at developer.apple.com › Certificates, Identifiers & Profiles › **Identifiers** › **+** › App IDs ›
   App. Description `WME Studio`, Bundle ID **Explicit** `com.greekcaptain.wmestudio`. Continue › Register.
2. **The app in App Store Connect**: appstoreconnect.apple.com › **Apps** › **+** › New App. Platform **iOS**, name
   `WME Studio` (or another free name), language, Bundle ID `com.greekcaptain.wmestudio`, SKU `wmestudio`,
   access **Full Access**.
3. **API key**: App Store Connect › **Users and Access** › **Integrations** › **App Store Connect API** › Team Keys ›
   **+**. Name `GitHub`, access **Admin**. Download the `.p8` file (only once possible) and note the **Key ID** and the
   **Issuer ID** shown above the list.
4. **Team ID**: developer.apple.com › **Account** › Membership details › Team ID.
5. **GitHub secrets**: this repository › **Settings** › **Secrets and variables** › **Actions** › New repository secret:
   - `APPLE_TEAM_ID`: the Team ID
   - `ASC_KEY_ID`: the Key ID
   - `ASC_ISSUER_ID`: the Issuer ID
   - `ASC_KEY_P8`: everything in the `.p8` file (open it in Notepad, copy all of it)
   - `STUDIO_FILE_URL`: the install link of the WME Studio to build into the app (your beta link from the Beta page).
     Studio's files are downloaded while the app is built and never stored in this repository.
6. **Actions** › **Send to TestFlight** › **Run workflow**. After 10–20 minutes the build shows in App Store Connect ›
   TestFlight. Add yourself under **Internal Testing** and install it with the **TestFlight** app.

Builds are for internal testers only (people in your App Store Connect team).
