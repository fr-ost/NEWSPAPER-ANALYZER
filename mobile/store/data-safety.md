# Data safety form: answers

Play Console: Monitor and improve > Policy and programs > App content > Data safety.
Rules read on 22 December 2026: https://support.google.com/googleplay/android-developer/answer/10787469

The form is needed for closed, open and production tracks, also for an app that
collects nothing. It must match the privacy policy and the APK that is live.

## Variant A: the build without Firebase (now)

| Question | Answer |
|---|---|
| Does your app collect or share any of the required user data types? | **No** |
| Privacy policy | the public page (../legal/privacy-policy.html), not a PDF, not a Google Doc |

The store then shows "No data collected" and "No data shared with third parties".

Why "No" is true, point by point:

- **Reads, answers, streak, saved items, settings:** stay on the phone. "Collect" means sending data off the device.
- **IP address:** GitHub, jsDelivr and Cloudflare see it when a file is downloaded. Google asks for it to be declared by how the developer uses it (for example, to work out a location). This app uses it for nothing and the developer never receives it. The privacy policy still says it.
- **Android backup:** goes to the reader's own Google account and the app never sees it. Google's answer: "if ... your app never collects or accesses the data ... your app does not need to declare".
- **Share, PDF, e-mail:** started by the reader, to a place the reader picks.
- **Links to newspapers:** open in the browser, outside the app.

Check before sending the form: `tool/check_release.sh` passes for the uploaded build, which proves that there is no Firebase, no Advertising ID permission and no permission beyond the list.

## Variant B: the first build with Firebase Cloud Messaging

Send this version of the form together with that release, not after it.

| Question | Answer |
|---|---|
| Does your app collect or share any of the required user data types? | **Yes** |
| Is all of the user data collected by your app encrypted in transit? | **Yes** |
| Account creation | My app does not allow users to create an account |
| Do you provide a way for users to request that their data is deleted? | **Yes** (only when switching the notification off runs `deleteToken()` and `FirebaseInstallations.instance.delete()`, and the policy names the e-mail address) |
| Data type | **Device or other IDs** only (Firebase installation ID) |
| Collected / shared | **Collected**; not shared (Google works as the developer's service provider) |
| Processed ephemerally? | **No** |
| Required or optional? | **Users can choose** (the daily notification is off until the reader turns it on: point 5 of [firebase-later.md](firebase-later.md)) |
| Why is it collected? | **App functionality** (the 8 am notification is a feature of the app) |

What the SDK sends, by Firebase's own table (https://firebase.google.com/docs/android/play-data-disclosure):

- Firebase installation ID (declared above).
- The app's version, when a topic is joined or left, and the Firebase user agent (Android version, device name, model, brand, SDK versions). Firebase says the user agent "is never linked to a user or device identifier". None of these is a data type of the form when it is not used to identify anyone (judgement). They are named in the privacy policy.

Not true any more, so change the form again, if any of these is added: Firebase Analytics, Crashlytics, export of delivery metrics to BigQuery, sign-in, payments, ads.
