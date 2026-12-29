plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
    alias(libs.plugins.ksp)
}

android {
    namespace = "com.rafaelsoh.dime"
    compileSdk {
        version = release(37) { minorApiLevel = 2 }
    }

    defaultConfig {
        applicationId = "com.rafaelsoh.dime"
        // 26 for variable fonts (the SF Pro Rounded stand-in) and java.time.
        minSdk = 26
        targetSdk = 36
        versionCode = 1
        versionName = "1.0.0"
    }

    // Release signing comes from the machine that builds it, never from the repository: set
    // DIME_KEYSTORE (a path), DIME_KEYSTORE_PASSWORD, DIME_KEY_ALIAS and DIME_KEY_PASSWORD as Gradle
    // properties (~/.gradle/gradle.properties) or environment variables. Without them, release builds are unsigned.
    fun secret(name: String) = providers.gradleProperty(name).orElse(providers.environmentVariable(name)).orNull
    val keystore = secret("DIME_KEYSTORE")
    if (keystore != null) {
        signingConfigs.create("release") {
            storeFile = file(keystore)
            storePassword = secret("DIME_KEYSTORE_PASSWORD")
            keyAlias = secret("DIME_KEY_ALIAS")
            keyPassword = secret("DIME_KEY_PASSWORD")
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
        // The release build under its own name and id, so it installs beside any Dime already on a phone, whatever key
        // signed that one. Signed with this machine's debug key: ./gradlew :app:assemblePreview
        create("preview") {
            initWith(getByName("release"))
            applicationIdSuffix = ".preview"
            versionNameSuffix = "-preview"
            signingConfig = signingConfigs.getByName("debug")
            matchingFallbacks += "release"
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        compose = true
        // The welcome page shows the version.
        buildConfig = true
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
        // Robolectric renders Compose on the JVM for screenshot tests (no emulator needed).
        unitTests.isIncludeAndroidResources = true
        unitTests.all { test ->
            // ./gradlew :app:testDebugUnitTest -Pscreenshots writes PNGs to app/build/screenshots.
            test.systemProperty("roborazzi.test.record", project.hasProperty("screenshots").toString())
            test.systemProperty("robolectric.graphicsMode", "NATIVE")
        }
    }
}

ksp {
    arg("room.schemaLocation", "$projectDir/schemas")
}

dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.navigation.compose)

    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.ui.graphics)
    implementation(libs.compose.foundation)
    implementation(libs.compose.material3)
    implementation(libs.haze)
    implementation(libs.emoji.picker)
    implementation(libs.compose.ui.tooling.preview)
    debugImplementation(libs.compose.ui.tooling)

    implementation(libs.room.runtime)
    implementation(libs.room.ktx)
    ksp(libs.room.compiler)

    implementation(libs.datastore.preferences)
    implementation(libs.kotlinx.serialization.json)
    implementation(libs.kotlinx.coroutines.android)

    testImplementation(libs.junit)
    testImplementation(libs.kotlinx.coroutines.test)
    testImplementation(libs.robolectric)
    testImplementation(libs.roborazzi)
    testImplementation(libs.roborazzi.compose)
    testImplementation(libs.androidx.test.ext.junit)
    testImplementation(platform(libs.compose.bom))
    testImplementation(libs.compose.ui.test.junit4)
    debugImplementation(libs.compose.ui.test.manifest)
}
