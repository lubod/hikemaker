# Release in Google Play

What the shop needs and what to answer in Play Console. The rules were read on 1 January 2027, check those marked ⚠ again before sending.

## Files

```bash
./gradlew bundleRelease -Pplay                                  # app/build/outputs/bundle/release/app-release.aab
./gradlew testReleaseUnitTest -Pstore --tests '*Store*Test'      # app/build/store: icon, banner, screens of a phone and of a foldable
```

- `-Pplay` signs with the **upload key**. Gradle finds it through `~/.config/ahoypeaks/play.properties` (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`) or the file named in `AHOYPEAKS_PLAY_KEY`. The key and its password never belong in the repository. A lost upload key can be reset in Play Console.
- The app signing key is made and kept by Google (the default for new apps).
- Without `-Pplay` the release is signed by the debug key of the computer, as the APK for installing by hand. Android does not replace one with the other: whoever changes to the version from the shop has to uninstall first, which deletes the recorded hikes. Save them as GPX before.
- Raise `versionCode` in `app/build.gradle.kts` for every bundle that is sent.
- English is the main language of the page, Slovak its translation. Texts are in `store/en-US/` and `store/sk-SK/`, pictures in `build/store/en` and `build/store/sk`, the privacy policy is [`PRIVACY.md`](PRIVACY.md).

The download has about 18 MB. The detailed maps come later from `ahoypeaks.org`, so the website has to be published before the app (see [`site/README.md`](../site/README.md)).

## Answers in Play Console

| Page | Answer |
| --- | --- |
| App or game, price | App, free, no ads, category Maps & Navigation |
| Privacy policy | `https://github.com/lubod/ahoypeaks/blob/main/ahoypeaks-android/PRIVACY.md` |
| App access | Everything is available without an account. Note for the reviewer below. |
| Data safety | No data collected, no data shared. What stays in the phone does not count as collected. The app only downloads the same files for everybody over HTTPS; the request has no position and no identifier ⚠. |
| Content rating | Reference or utility app; no violence, no contact between users, no sharing of position with others, no purchases |
| Target audience | 13 and older, not made for children |
| Advertising ID, news, government, financial features | No |
| Health apps ⚠ | It records the distance, time and climb of a hike. If the form offers activity and fitness, choose it, otherwise no health features. |
| AI-generated content ⚠ | The icon and the banner were composed with the help of an AI tool, so declare them. The screens are real pictures of the app. |

**Note for the reviewer (App access)**

> The maps cover mountains of Slovakia. Outside them the app says that it has no map of the place; everything except the live position can be tested anywhere. On the first start choose "High and Western Tatras" and wait until the detailed map (27 MB) is downloaded. Tap the search line, write Téryho and choose Téryho chata: "View from there" shows the drawn view with names, "Route here" finds the way from the nearest trailhead and "Walk in 3D" walks along it. To test the navigation, simulate the position 49.1588, 20.2250 (Hrebienok), make the same route and tap "Set off"; "End" finishes the navigation and the recording.

**Foreground service, type location**

> Use: navigation. The user starts it by tapping "Set off" (leads along the route and records the hike) and ends it by "End" in the app. The app speaks the turns of hiking trails and records the hike while the phone is locked in a pocket. If the task were deferred or interrupted, the hiker would miss a turn in the mountains and the record of the hike would have gaps. An ongoing notification with the next turn is visible all the time. Before the first use the app explains it and asks for an agreement. The position is not sent anywhere, the internet serves only for downloading maps and the weather.

The form wants a link to a video (an unlisted one on YouTube is enough), about 30 seconds:

1. the map with a route, tap "Set off";
2. the explanation "Position also with the screen off", tap "I agree", then the question of Android about the position;
3. the instruction at the top of the map, the notification with the next turn, the phone locked and the notification on the locked screen;
4. "End" and "End and save", the notification disappears.

**Precise location** ⚠ (compulsory from 27 January 2027)

> Use: navigation for walking, and live tracking. Trails in the mountains are often tens of metres apart and junctions follow shortly after each other. With the approximate position (kilometres) the app could neither tell the trail nor a turn nor the names of the mountains in the camera picture. A button for a single position is not enough, because the navigation and the recording go on for hours. The position is used only in the phone.

The app does not ask for `ACCESS_BACKGROUND_LOCATION`, so the form for the position in the background should not appear. If a reviewer asks for it, the explanation and the agreement are in the app already (`explainBackground` in `MainActivity.kt`).

## Order of the steps

1. Developer account: a fee and a check of identity. Google shows the legal name, the country and the e-mail for developers on the page of a free app. Choose the type of the account well: personal accounts made after 13 November 2023 need a **closed test with at least 12 people for 14 days without a break** before the release for everybody.
2. New app, texts, pictures and the answers above.
3. Internal test: up to 100 people by e-mail, within minutes. Check the version from the shop on real phones.
4. Closed test, feedback, then the request for production.

## Dates ahead

- **April 2027:** new and updated apps have to fill foldable displays and keep their state when the window changes, and the page needs 3 screens of a foldable. The app does not lock the orientation and is not started again when the window changes; `StoreTest` makes the screens.
- **August 2027:** new versions have to target Android 17 (API 37).
