import java.time.Duration

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

// The heights and the trails are those of the game; they are not kept twice in the repository
val terrain = rootDir.resolve("../hikemaker-godot/assets/terrain")
val ownLand = rootDir.resolve("land") // areas the game does not have, made by tools/build_land.py
val landAssets = layout.buildDirectory.dir("land")
val copyLand = tasks.register<Sync>("copyLand") {
    from(terrain) {
        include("tatry/*", "nizke_tatry/*", "slovensky_raj/*")
        exclude("**/cover.bin")
        into("land")
    }
    from(ownLand) { into("land") }
    into(landAssets)
}

android {
    namespace = "io.github.lubod.hikemaker"
    compileSdk = 36

    defaultConfig {
        applicationId = "io.github.lubod.hikemaker"
        minSdk = 29
        targetSdk = 36
        versionCode = 3
        versionName = "0.3"
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
            // The prototype is installed by hand; Google Play will need a key of its own
            signingConfig = signingConfigs.getByName("debug")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    // The height files are packed already
    androidResources {
        noCompress += "bin"
    }
    sourceSets["main"].assets.srcDir(landAssets)
    testOptions {
        unitTests {
            isIncludeAndroidResources = true
            all {
                it.maxHeapSize = "3g"
                it.timeout.set(Duration.ofMinutes(4))
                it.systemProperty("terrain", terrain.canonicalPath)
                it.systemProperty("ownLand", ownLand.path)
                it.systemProperty("pictures", layout.buildDirectory.dir("pictures").get().asFile.path)
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

tasks.named("preBuild") { dependsOn(copyLand) }

dependencies {
    implementation("androidx.activity:activity-ktx:1.10.1")
    implementation("androidx.core:core-ktx:1.16.0")
    val camera = "1.5.3"
    implementation("androidx.camera:camera-camera2:$camera")
    implementation("androidx.camera:camera-lifecycle:$camera")
    implementation("androidx.camera:camera-view:$camera")

    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.16")
}
