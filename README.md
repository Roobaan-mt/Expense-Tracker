# Expense Tracker

A collaborative expense tracker built with Flutter. Every expense group is a **Google Sheet in
the owner's own Google Drive**. There is no backend server, no database and no hosting cost.

## Architecture

```
Flutter app (Android / iOS)
 ├─ Google Sign-In (google_sign_in 7)          identity + OAuth access token
 ├─ Google Sheets API v4                       read/write expenses
 └─ Google Drive API v3                        create, list, share, trash sheets
                                               + per-user settings in appDataFolder
```

| Layer | Files |
|---|---|
| Models | `lib/models/` (`Expense`, `CategoryDef`, `SheetSummary`, `SheetMeta`, `Member`) |
| Storage | `lib/services/backend.dart` (interface), `google_backend.dart` (Drive + Sheets), `demo_backend.dart` (in-memory sample data) |
| Auth | `lib/services/auth_service.dart` (sign-in, scopes, token refresh on 401) |
| State | `lib/state/controllers.dart` (`provider` + `ChangeNotifier`, optimistic updates with rollback) |
| Analytics | `lib/analytics/analytics.dart` (pure functions, unit tested) |
| UI | `lib/screens/`, `lib/widgets/` (Material 3, light/dark, `fl_chart`) |

### How a spreadsheet is laid out

| Tab | Contents |
|---|---|
| `Dashboard` | Totals per month and per category, written as live formulas so the sheet is useful in Google Sheets too |
| `March 2025`, `February 2025`, … | One tab per month, **created only when the first expense for that month is added**. Columns: ID (hidden), Date, Amount, Category, Description, Paid By, Payment Method, Notes, Created By, Created At, Updated At |
| `_Meta` (hidden) | Currency, a copy of the collaborator list, custom categories |

The month is always derived from the expense date. An expense dated March 2025 goes to the
`March 2025` tab whatever today's date is. Changing an expense's date moves its row to the right
tab. When a month's last expense is deleted, that empty tab is removed.

Rows typed directly into Google Sheets are picked up too; the app assigns them an ID the next
time it loads the sheet.

### Data safety

* Scopes are minimal: `drive.file` (only files this app created or the user added),
  `drive.appdata` (a hidden settings file) and `spreadsheets`.
* **Remove from app** only adds the sheet to a hidden list stored in the user's Drive
  `appDataFolder`. It syncs across devices and never touches the file or other collaborators.
  Hidden sheets can be restored under Settings › Hidden spreadsheets.
* **Delete** is owner-only, asks for typed confirmation, and moves the file to Drive trash
  (recoverable for 30 days).
* Signing out or uninstalling deletes nothing. All data is in Drive.

### Sharing

The owner invites people by email (Editor or Viewer) through a Drive permission. Google then
sends them an email with the link. Drive enforces roles: a viewer can't write even through the API.

Because of the privacy-friendly `drive.file` scope, Google does not let the app list *other
people's* files on its own. The invitee taps **Add shared spreadsheet** (the link icon on the
home screen) and pastes the link from the invitation email, or one the owner copied from the
Collaborators screen. The app remembers it in the invitee's Drive appDataFolder, so it shows up
under **Shared with me** on all their devices.

## Setup: Google Cloud (one time, free)

1. Create a project at <https://console.cloud.google.com/>.
2. **APIs & Services › Library**: enable **Google Sheets API** and **Google Drive API**.
3. **OAuth consent screen**: choose External, fill in the app name and support email, and add
   these scopes:
   `.../auth/drive.file`, `.../auth/drive.appdata`, `.../auth/spreadsheets`.
   While the app is in *Testing*, add the Google accounts that will use it as **test users**
   (up to 100).
4. **Credentials › Create credentials › OAuth client ID**:
   * **Android**: package name `com.roo.expensetracker.expense_tracker` and the SHA-1 of your
     signing key. For the debug key:
     `keytool -list -v -keystore ~/.android/debug.keystore -alias androiddebugkey -storepass android -keypass android`
   * **Web application**: no settings needed. Copy its **client ID**; this is the
     `serverClientId` Android needs.
   * (iOS only) **iOS** client with bundle ID `com.roo.expensetracker.expenseTracker`.
5. Copy `config/google.example.json` to `config/google.json` and paste the **Web** client ID
   into `GOOGLE_SERVER_CLIENT_ID`. `config/google.json` is git-ignored.

## Run

```bash
flutter pub get
flutter run --dart-define-from-file=config/google.json
```

In Android Studio: **Run › Edit Configurations › Additional run args**:
`--dart-define-from-file=config/google.json`

Without configuration you can still tap **Explore the demo** on the welcome screen. It runs the
whole app on in-memory sample data.

Release build:

```bash
flutter build apk --release --dart-define-from-file=config/google.json
```

(Add your release keystore's SHA-1 to the Android OAuth client as well.)

### iOS notes

Add the iOS client ID as `GOOGLE_CLIENT_ID` in `config/google.json`. In `ios/Runner/Info.plist`,
add `GIDClientID` and a URL scheme with the *reversed* iOS client ID, as described in the
`google_sign_in_ios` README.

## Tests

```bash
flutter analyze
flutter test
```

Unit tests cover month routing, sheet row parsing (including formula-injection escaping), the
analytics for every filter, link parsing and the demo backend. A widget test runs the demo flow
end to end: open a sheet, switch filters, add an expense, then search for it.
