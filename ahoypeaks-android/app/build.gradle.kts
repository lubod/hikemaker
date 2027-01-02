import groovy.json.JsonOutput
import groovy.json.JsonSlurper
import java.time.Duration
import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

// The heights are those of the game; they are not kept twice in the repository
val terrain = rootDir.resolve("../ahoypeaks-godot/assets/terrain")
val ownLand = rootDir.resolve("land") // areas the game does not have, made by tools/build_land.py
val landAssets = layout.buildDirectory.dir("land")
val copyLand = tasks.register<Sync>("copyLand") {
    from(terrain) {
        include("tatry/*", "nizke_tatry/*", "slovensky_raj/*")
        exclude("**/cover.bin", "**/map.json")
        into("land")
    }
    from(ownLand) {
        exclude("**/map.json")
        into("land")
    }
    into(landAssets)
    // Trails and places of map.json are in the app in another form, see tools/build_map.py
    val maps = (listOf("tatry", "nizke_tatry", "slovensky_raj").map(terrain::resolve) + ownLand.listFiles()!!.filter { it.isDirectory }).map { it.resolve("map.json") }
    inputs.files(maps)
    doLast {
        for (map in maps) landAssets.get().file("land/${map.parentFile.name}/meta.json").asFile.writeText(JsonOutput.toJson((JsonSlurper().parse(map) as Map<*, *>)["meta"]))
    }
}

// Google Play takes only bundles signed by the upload key, which is kept outside of the repository: bundleRelease -Pplay
val playKey = if (!hasProperty("play")) null else Properties().apply {
    val file = File(System.getenv("AHOYPEAKS_PLAY_KEY") ?: "${System.getProperty("user.home")}/.config/ahoypeaks/play.properties")
    require(file.exists()) { "The upload key is missing, $file should say storeFile, storePassword, keyAlias and keyPassword" }
    file.inputStream().use(::load)
}

android {
    namespace = "io.github.lubod.ahoypeaks"
    compileSdk = 36

    defaultConfig {
        applicationId = "io.github.lubod.ahoypeaks"
        minSdk = 29
        targetSdk = 36
        versionCode = 10
        versionName = "0.10"
    }

    if (playKey != null) signingConfigs.create("play") {
        storeFile = file(playKey.getProperty("storeFile"))
        storePassword = playKey.getProperty("storePassword")
        keyAlias = playKey.getProperty("keyAlias")
        keyPassword = playKey.getProperty("keyPassword")
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
            // The APK that is installed by hand keeps the key of this computer, so that it still replaces the older ones
            signingConfig = signingConfigs.getByName(if (playKey != null) "play" else "debug")
        }
    }
    // Whoever changes the language in the mountains has no internet for the texts that the shop left out
    bundle { language { enableSplit = false } }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    // The height files are packed already
    androidResources {
        noCompress += "bin"
        // The libraries bring a hundred languages; then a phone in Czech would not get the Slovak texts as its second choice
        localeFilters += listOf("en", "sk")
    }
    sourceSets["main"].assets.srcDir(landAssets)
    testOptions {
        unitTests {
            isIncludeAndroidResources = true
            all {
                it.maxHeapSize = "3g"
                it.maxParallelForks = (Runtime.getRuntime().availableProcessors() / 4).coerceIn(1, 4)
                it.timeout.set(Duration.ofMinutes(4))
                it.systemProperty("land", landAssets.get().asFile.path)
                it.systemProperty("pictures", layout.buildDirectory.dir("pictures").get().asFile.path)
                if (hasProperty("store")) it.systemProperty("store", layout.buildDirectory.dir("store").get().asFile.path)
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
    // Draws the 3D walk in the tests with the OpenGL ES of this computer
    val lwjgl = "3.4.3"
    testImplementation("org.lwjgl:lwjgl:$lwjgl")
    testImplementation("org.lwjgl:lwjgl-egl:$lwjgl")
    testImplementation("org.lwjgl:lwjgl-opengles:$lwjgl")
    testImplementation("org.khronos:opengl-api:gl1.1-android-2.1_r1") // the interfaces that GLSurfaceView needs, Robolectric does not have them
    testRuntimeOnly("org.lwjgl:lwjgl:$lwjgl:natives-linux")
    testRuntimeOnly("org.lwjgl:lwjgl-opengles:$lwjgl:natives-linux")
}
