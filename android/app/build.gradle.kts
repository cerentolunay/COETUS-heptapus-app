import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    id("com.google.gms.google-services")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releasePropertiesFile = rootProject.file("key.properties")
val releaseProperties = Properties().apply {
    if (releasePropertiesFile.isFile) {
        releasePropertiesFile.inputStream().use { load(it) }
    }
}
val releaseKeyFile = releaseProperties.getProperty("storeFile")
    ?.takeIf { it.isNotBlank() }?.let { rootProject.file(it) }

fun requireReleaseSigning() {
    require(releasePropertiesFile.isFile) {
        "Release signing requires android/key.properties. Run tool/New-AndroidUploadKey.ps1 or configure your existing upload key."
    }
    for (name in listOf("storeFile", "storePassword", "keyAlias", "keyPassword")) {
        val value = releaseProperties.getProperty(name)
        require(!value.isNullOrBlank() && !value.contains("CHANGE_ME")) {
            "Release signing property '$name' is missing or still contains an example value."
        }
    }
    require(releaseKeyFile?.isFile == true) {
        "Release signing keystore was not found. Restore the existing key; do not replace a published app's key."
    }
}

if (gradle.startParameter.taskNames.any { it.contains("release", ignoreCase = true) }) {
    requireReleaseSigning()
}

android {
    namespace = "com.heptapus.coetus"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.heptapus.coetus"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            storeFile = releaseKeyFile
            storePassword = releaseProperties.getProperty("storePassword")
            keyAlias = releaseProperties.getProperty("keyAlias")
            keyPassword = releaseProperties.getProperty("keyPassword")
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
        }
    }
}

// Also protect aggregate tasks such as `build`, which schedule release variants.
tasks.matching { it.name.startsWith("validateSigning") && it.name.endsWith("Release") }
    .configureEach { doFirst { requireReleaseSigning() } }

flutter {
    source = "../.."
}

dependencies {
    // Firebase Android BoM keeps Firebase SDK versions compatible.
    implementation(platform("com.google.firebase:firebase-bom:34.12.0"))

    implementation("com.google.firebase:firebase-auth")
    implementation("com.google.firebase:firebase-firestore")
}
