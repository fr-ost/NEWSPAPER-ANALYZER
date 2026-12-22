# Changes to the privacy policy for the first build that contains Firebase

The app has no Firebase now, and its privacy policy says so. This is what to
change in [../legal/](../legal/) for the release that brings it
(google-services.json). Publish the web page before that release goes out, raise
the policy's version to 1.1 and change its date, in both texts and in
`tool/legal.py`; [data-safety.md](data-safety.md), variant B, goes with it.

## English

**"In short": add a fourth bullet**

- If you turn on the daily notification, Google's Firebase service keeps a random ID for this installation of the app, so that it can deliver the notification.

**Section 3: replace it with**

> ## 3. Notifications
>
> The evening reminder is made by the app itself, on your phone.
>
> The 8 am notification comes through Firebase Cloud Messaging, a service of Google, and only if you turn it on. Firebase then gives this installation of the app a random ID (Firebase installation ID) and keeps it with the app's version and the topic "daily". Google also receives technical details with each request: IP address, Android version and phone model. The ID is not your name, number or email address, and I can't use it to find out who you are. I use it for one thing only: to send the same notification to everyone who follows the topic.
>
> When you turn the daily notification off, the app leaves the topic and deletes its registration and its installation ID. Google removes a deleted installation ID from its live and backup systems within 180 days. A registration that has not been used for 270 days expires by itself. More: [Privacy and security in Firebase](https://firebase.google.com/support/privacy).

**Section 6: the bullet on notifications becomes**

- **Notifications:** only if you turn them on; on Android 13 and later you must also allow them.

**Section 9: add a bullet, and take out "The app itself sends me nothing about you."**

- **At Firebase:** until you turn the daily notification off, or as described in section 3. You can also ask me by email.

## বাংলা

**"সংক্ষেপে": চতুর্থ লাইন যোগ করুন**

- প্রতিদিনের নোটিফিকেশন চালু করলে তা পৌঁছানোর জন্য Google-এর Firebase সেবা এই ইনস্টলেশনের একটি এলোমেলো আইডি রাখে।

**৩ নম্বর অংশের বদলে**

> ## ৩. নোটিফিকেশন
>
> রাতের রিমাইন্ডার অ্যাপ নিজেই আপনার ফোনে তৈরি করে।
>
> সকাল ৮টার নোটিফিকেশন আসে Google-এর Firebase Cloud Messaging সেবার মাধ্যমে, শুধু আপনি চালু করলে। তখন Firebase এই ইনস্টলেশনকে একটি এলোমেলো আইডি (Firebase installation ID) দেয় এবং অ্যাপের সংস্করণ ও "daily" টপিকের সঙ্গে তা রাখে। প্রতিটি অনুরোধের সঙ্গে Google কিছু কারিগরি তথ্যও পায়: IP address, অ্যান্ড্রয়েডের সংস্করণ ও ফোনের মডেল। আইডিটি আপনার নাম, নম্বর বা ইমেইল নয়; তা দিয়ে আমি আপনাকে চিনতে পারি না। আমি এটি একটি কাজেই ব্যবহার করি: যারা এই টপিক চালু রেখেছেন, তাদের সবার কাছে একই নোটিফিকেশন পাঠাতে।
>
> নোটিফিকেশন বন্ধ করলে অ্যাপ টপিকটি ছেড়ে দেয় এবং নিজের রেজিস্ট্রেশন ও ইনস্টলেশন আইডি মুছে দেয়। মুছে দেওয়া আইডি Google ১৮০ দিনের মধ্যে তাদের চলতি ও ব্যাকআপ সিস্টেম থেকে সরায়। ২৭০ দিন ব্যবহার না হলে রেজিস্ট্রেশন নিজে থেকেই বাতিল হয়। বিস্তারিত: [Privacy and security in Firebase](https://firebase.google.com/support/privacy)।

**৬ নম্বর অংশে নোটিফিকেশনের লাইনটি হবে**

- **নোটিফিকেশন:** শুধু আপনি চালু করলে; Android 13 বা তার পরের ফোনে আপনার অনুমতিও লাগে।

**৯ নম্বর অংশে একটি লাইন যোগ করুন, আর "অ্যাপ নিজে আপনার সম্পর্কে আমার কাছে কিছুই পাঠায় না।" বাদ দিন**

- **Firebase-এ:** আপনি প্রতিদিনের নোটিফিকেশন বন্ধ না করা পর্যন্ত, অথবা ৩ নম্বর অংশে যেমন লেখা। ইমেইলে আমাকেও বলতে পারেন।

## What the app must do for this text to be true

1. `<meta-data android:name="firebase_messaging_auto_init_enabled" android:value="false" />` in the manifest, so nothing is registered before the reader agrees.
2. Switch on: show this first, then `setAutoInitEnabled(true)` and `subscribeToTopic('daily')`:
   > নোটিফিকেশন পৌঁছাতে অ্যাপটি Google-এর Firebase সেবা ব্যবহার করে। চালু করলে Firebase এই ইনস্টলেশনের একটি এলোমেলো আইডি, অ্যাপের সংস্করণ, ফোনের মডেল ও IP address পায়; আপনার নাম বা ফোন নম্বর পায় না। সেটিংস থেকে যেকোনো সময় বন্ধ করতে পারবেন।
3. Switch off: `unsubscribeFromTopic('daily')`, `deleteToken()`, `setAutoInitEnabled(false)`, `FirebaseInstallations.instance.delete()` (package firebase_app_installations, 0.5.3 on 2026-12-14).
4. No firebase_analytics, no crashlytics, `setDeliveryMetricsExportToBigQuery` never called.
5. Without Firebase the morning notification is on from the first start (`dailyNotice` in `lib/data/settings.dart`), and Android 12 and earlier never ask. With Firebase it must be off until the reader has seen the text in 2 and turned it on, also after an update from a build without Firebase.
