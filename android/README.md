# Dime for Android

A Kotlin and Jetpack Compose port of Dime that looks the same as the iOS app. It lives in this folder only and is
never part of the iOS build, the App Store build, or iOS CI.

**Status and plan: [PLAN.md](PLAN.md).** Read it before working on the Android app.

## Build
Requires JDK 21 and the Android SDK (`platforms;android-37.2`). Open this `android/` folder in Android Studio, or:

```sh
cd android
./gradlew :app:assembleDebug                     # APK in app/build/outputs/apk/debug/
./gradlew :app:testDebugUnitTest                 # unit tests
./gradlew :app:testDebugUnitTest -Pscreenshots   # plus screen renders in app/build/screenshots/
```

## Layout
```
app/src/main/java/com/rafaelsoh/dime/
  data/db/       Room database and the one DAO
  data/prefs/    Settings (same keys as iOS UserDefaults)
  data/backup/   iOS-compatible backup JSON, merging restore, automatic backups
  domain/        Plain-Kotlin logic ported from Swift, unit tested
  ui/theme/      Dime colours, fonts, theme
  ui/home/       Home screen and custom tab bar
tools/           Asset conversion scripts (iOS asset catalog to Android resources)
licenses/        Font licence (Allo, OFL)
```
