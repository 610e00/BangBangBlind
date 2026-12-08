plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    // 行人號誌離線辨識:OpenCV 與 YOLO 都帶 libc++_shared.so,取第一個避免重複檔案錯誤
    packaging {
        jniLibs {
            pickFirsts.add("**/libc++_shared.so")
        }
    }

    namespace = "com.example.flutter_application_1"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    androidResources {
        noCompress += "tflite"
    }    

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.flutter_application_1"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            // 2026-11-03：關閉程式碼壓縮（R8），避免 YOLO／LiteRT／MediaPipe 的類別被誤刪導致一開就閃退
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    // 人臉偵測
    implementation("com.google.mediapipe:tasks-vision:0.10.8")
    // 特徵比對 MobileFaceNet
    // 2026-11-03：避障套件（ultralytics_yolo）已帶 LiteRT（com.google.ai.edge.litert），
    // 它提供同樣的 org.tensorflow.lite.* 類別，所以不能再單獨加 tensorflow-lite（會重複類別）。
    // 人臉模組用到的 org.tensorflow.lite.Interpreter 由 LiteRT 提供。
    // 但 App 本身編譯人臉程式要看得到這些類別，所以明確加上同一版 LiteRT（與避障套件解析出的 2.1.5 相同，不會重複）。
    implementation("com.google.ai.edge.litert:litert:2.1.5")
    // 行人號誌離線辨識:切數字用的 OpenCV(來源:組員離線分支,同版本 4.11.0)
    implementation("org.opencv:opencv:4.11.0")
}
