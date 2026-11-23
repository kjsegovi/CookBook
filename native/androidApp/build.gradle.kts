import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.compose.compiler)
}

// Publishable keys only (public by design); see backends.properties.
val backends = Properties().apply { rootProject.file("backends.properties").reader().use { load(it) } }
fun backend(key: String) = "\"" + backends.getProperty(key) + "\""

// -Pcookbook.backend=local points debug builds at the synthetic backend (tests/fixtures/preview-backend.mjs).
val localBackend = providers.gradleProperty("cookbook.backend").orNull == "local"

android {
    namespace = "app.cookbook.android"
    compileSdk = 37

    defaultConfig {
        applicationId = "app.cookbook.mobile"
        minSdk = 26
        targetSdk = 37
        versionCode = 1
        versionName = "0.1.0"
        buildConfigField("String", "PUBLIC_APP_URL", backend("publicAppUrl"))
    }

    buildFeatures {
        buildConfig = true
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
            if (localBackend) {
                buildConfigField("String", "SUPABASE_URL", backend("local.android.url"))
                buildConfigField("String", "PUBLISHABLE_KEY", backend("local.key"))
                buildConfigField("String", "BUILD_NAME", "\"local\"")
            } else {
                buildConfigField("String", "SUPABASE_URL", backend("staging.url"))
                buildConfigField("String", "PUBLISHABLE_KEY", backend("staging.key"))
                buildConfigField("String", "BUILD_NAME", "\"debug\"")
            }
        }
        release {
            buildConfigField("String", "SUPABASE_URL", backend("production.url"))
            buildConfigField("String", "PUBLISHABLE_KEY", backend("production.key"))
            buildConfigField("String", "BUILD_NAME", "\"release\"")
            isMinifyEnabled = false
        }
    }

    sourceSets {
        // The local build may use plain HTTP to the emulator's host loopback (10.0.2.2) only.
        // Android 17 also asks for the local network permission to reach 10.0.2.2 (src/local/AndroidManifest.xml).
        if (localBackend) getByName("debug").apply {
            res.directories.add("src/local/res")
            manifest.srcFile("src/local/AndroidManifest.xml")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

dependencies {
    implementation(project(":composeApp"))
    implementation(project(":shared"))
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.process)
    implementation(libs.kotlinx.coroutines.core)
}
