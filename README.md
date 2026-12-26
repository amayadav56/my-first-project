# My Expense Tracker

Offline-first Android expense tracker for Personal and Business transactions, INR currency.

## Build
GitHub Actions builds the Android APK in the cloud. Open Actions → Build Android APK → Run workflow (or push to master). Download the `MyExpenseTracker-APK` artifact and extract `app-release.apk`.

## Local data
Transactions are stored in SQLite on the device. No backend or hosting is used.

## Manual Drive backup between phones
Use the cloud icon menu:
- Backup to Drive: Android's save-file picker opens. Choose a Google Drive location if the Drive app/provider is available.
- Restore / merge backup: select the JSON backup from Google Drive. Existing transaction IDs are kept; new IDs are merged without duplicating existing rows.

This initial build provides local expense/income tracking and manual JSON backup/merge. Google account sign-in is not required because Android's system file picker handles Drive file access.
