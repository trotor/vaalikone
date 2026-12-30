import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
    id("org.jetbrains.kotlin.plugin.serialization")
}

val ios = rootDir.resolve("../ios/Vaalikone")

/** Sama versio kuin iOS:ssä: Versio.xcconfig on ainoa lähde. */
val versio = ios.resolve("Versio.xcconfig").readLines()
    .filter { "=" in it && !it.startsWith("//") }
    .associate { it.substringBefore("=").trim() to it.substringAfter("=").trim() }

/** Allekirjoitustiedot ovat repon ulkopuolella. Ilman niitä julkaisupakettia ei synny. */
val avaintiedosto = file(providers.environmentVariable("VAALIKONE_KEYSTORE_PROPERTIES").orNull
    ?: "${System.getProperty("user.home")}/Documents/keystores/vaalikone-keystore.properties")
val avaimet = Properties().apply { if (avaintiedosto.canRead()) avaintiedosto.inputStream().use(::load) }

android {
    namespace = "fi.inetor.vaalikone"
    compileSdk = 37

    defaultConfig {
        applicationId = "fi.inetor.vaalikone"
        minSdk = 26
        targetSdk = 36
        versionName = versio.getValue("MARKETING_VERSION")
        versionCode = versio.getValue("CURRENT_PROJECT_VERSION").toInt()
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }
    androidResources { localeFilters += "fi" }
    signingConfigs {
        if (!avaimet.isEmpty) create("julkaisu") {
            storeFile = file(avaimet.getProperty("storeFile"))
            storePassword = avaimet.getProperty("storePassword")
            keyAlias = avaimet.getProperty("keyAlias")
            keyPassword = avaimet.getProperty("keyPassword")
        }
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
            signingConfig = signingConfigs.findByName("julkaisu")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }
    // Samat testit ajetaan JVM:ssä ja laitteella: Androidin regex-moottori on eri kuin JDK:n
    sourceSets {
        getByName("test").kotlin.directories += "src/yhteisetTestit/java"
        getByName("androidTest").kotlin.directories += "src/yhteisetTestit/java"
    }
    testOptions.unitTests.all { it.systemProperty("vaalikone.juuri", rootDir.resolve("..").canonicalPath) }
}

/** Kanta ja kyselyt tulevat iOS-projektista, joten sovelluksilla on aina sama aineisto. */
abstract class KopioiAineisto : DefaultTask() {
    @get:InputFiles @get:PathSensitive(PathSensitivity.NAME_ONLY) abstract val tiedostot: ConfigurableFileCollection
    @get:OutputDirectory abstract val kohde: DirectoryProperty
    @get:Inject abstract val fs: FileSystemOperations

    @TaskAction fun kopioi() {
        check(tiedostot.any { it.name == "vaalikone-app.db" && it.exists() }) {
            "Aineisto puuttuu. Aja ensin scripts/paivita_sovelluskanta.sh"
        }
        fs.sync { from(tiedostot); into(kohde) }
    }
}
val aineisto = tasks.register<KopioiAineisto>("kopioiAineisto") {
    tiedostot.from(ios.resolve("Vaalikone/vaalikone-app.db"))
    tiedostot.from(fileTree(ios.resolve("VaalikoneData/Sources/VaalikoneData/Resources")) { include("*.json") })
}
androidComponents.onVariants { it.sources.assets?.addGeneratedSourceDirectory(aineisto, KopioiAineisto::kohde) }

tasks.matching { it.name == "bundleRelease" || it.name == "assembleRelease" }.configureEach {
    val puuttuu = avaimet.isEmpty
    val polku = avaintiedosto.path
    doFirst { check(!puuttuu) { "Allekirjoitusavain puuttuu: $polku" } }
}

dependencies {
    val bom = platform("androidx.compose:compose-bom:2026.09.00")
    implementation(bom)
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.material:material-icons-extended:1.7.8")
    implementation("androidx.activity:activity-compose:1.13.1")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.11.1")
    implementation("androidx.sqlite:sqlite-bundled:2.7.1")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.13.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")

    testImplementation("junit:junit:4.13.2")
    testImplementation("androidx.sqlite:sqlite-bundled-jvm:2.7.1")
    androidTestImplementation("junit:junit:4.13.2")
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("androidx.test.ext:junit:1.3.0")
}
