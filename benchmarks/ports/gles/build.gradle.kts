plugins {
    id("com.android.application") version "9.1.0"
}

android {
    namespace = "org.hyperblur.projection"
    compileSdk = 35
    defaultConfig {
        minSdk = 31
        targetSdk = 35
        versionCode = 1
        versionName = "1.0"
    }
    sourceSets["main"].assets.srcDir("../../../build/ports/glass")
    buildTypes["release"].signingConfig = signingConfigs["debug"]
}
