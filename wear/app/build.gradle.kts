plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.safetyalrt.alrt.wear"
    compileSdk = 35

    defaultConfig {
        // Same application id as the phone app: the Wear Data Layer only
        // delivers a phone app's data to the watch app with the same id.
        applicationId = "com.safetyalrt.alrt"
        minSdk = 30
        targetSdk = 35
        versionCode = 1
        versionName = "1.0.0"
    }

    // TEST signing (owner, 7 Dec 2026): the watch app must carry the same
    // certificate as the phone's TEST app, or the Wear Data Layer will not
    // pair them. CI passes the TEST keystore through these variables; without
    // them the dev flavour falls back to the debug key (compile checks only).
    val testStore = System.getenv("WEAR_TEST_STORE_FILE")
    signingConfigs {
        if (testStore != null) {
            create("test") {
                storeFile = file(testStore)
                storePassword = System.getenv("WEAR_TEST_STORE_PASSWORD")
                keyAlias = System.getenv("WEAR_TEST_KEY_ALIAS")
                keyPassword = System.getenv("WEAR_TEST_KEY_PASSWORD")
            }
        }
    }

    flavorDimensions += "default"
    productFlavors {
        create("dev") {
            dimension = "default"
            applicationIdSuffix = ".dev"
            resValue("string", "app_name", "ALRT Dev")
            if (testStore != null) signingConfig = signingConfigs.getByName("test")
        }
        create("prod") {
            dimension = "default"
            resValue("string", "app_name", "ALRT")
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
}

dependencies {
    implementation("com.google.android.gms:play-services-wearable:19.0.0")
    implementation("androidx.wear:wear:1.3.0")
    implementation("androidx.core:core-ktx:1.15.0")
}
