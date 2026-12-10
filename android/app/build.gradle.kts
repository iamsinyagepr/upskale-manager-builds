import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
    id("com.google.firebase.crashlytics")
}

// Gradle does NOT expose local.properties as project properties - the Android
// plugin reads sdk.dir out of it and nothing else - so a MAPS_API_KEY put there
// is invisible to findProperty and the manifest placeholder resolves empty. The
// Maps SDK then fails with "Authorization failure ... API Key:" and renders
// blank tiles. So load the file explicitly. Same shape as the customer app's.
val localProperties = Properties().apply {
    val file = rootProject.file("local.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}

// The release signing identity. Never committed — key.properties and the
// .jks it points at are both in android/.gitignore, because a signing key is
// the app's permanent identity: whoever holds it can publish updates Android
// (and the Play Store) will accept as coming from the same app, and losing
// it means every future release has to ship under a new identity that no
// existing install will silently upgrade to. Missing on a machine that has
// not been given the file is a build error, not a silent debug-signed
// fallback — publishing a "release" nobody can actually update from is worse
// than a build that refuses to run.
val keystoreProperties = Properties().apply {
    // A custom build (scripts/build_brand.sh, Tillset, or the brand's own
    // GitHub workflow) passes the brand's key in the environment instead, so
    // it never writes a key.properties next to Upskale's.
    val envStore = System.getenv("KEYSTORE_PATH")
    if (!envStore.isNullOrBlank()) {
        setProperty("storeFile", envStore)
        setProperty("storePassword", System.getenv("KEYSTORE_PASSWORD") ?: "")
        setProperty("keyAlias", System.getenv("KEY_ALIAS") ?: "")
        setProperty("keyPassword", System.getenv("KEY_PASSWORD") ?: "")
    } else {
        val file = rootProject.file("key.properties")
        if (file.exists()) file.inputStream().use { load(it) }
    }
}

// **A business's custom build: its own names and package names.** Set by
// BRAND_FILE, the build/brand/brand.json that tool/brand/apply.mjs writes from
// a brand kit (brand/brand.schema.json). apply has validated it already; this
// checks the two things that reach the manifest again, because a build should
// not trust a file because of where it came from. Without BRAND_FILE nothing
// here changes Upskale's own apps.
data class AppIdentity(val applicationId: String, val label: String, val enabled: Boolean)

val upskaleApps = mapOf(
    "manager" to AppIdentity("za.co.onln.core", "Upskale Manager", true),
    "kitchen" to AppIdentity("za.co.onln.kitchen", "Upskale Kitchen", true),
    "coordinator" to AppIdentity("za.co.onln.coordinator", "Upskale Coordinator", true),
    "driver" to AppIdentity("za.co.onln.driver", "Upskale Driver", true),
)

val appIdentities: Map<String, AppIdentity> = System.getenv("BRAND_FILE")
    ?.takeIf { it.isNotBlank() }
    ?.let { path ->
        @Suppress("UNCHECKED_CAST")
        val kit = groovy.json.JsonSlurper().parse(file(path)) as Map<String, Any?>
        @Suppress("UNCHECKED_CAST")
        val apps = kit["apps"] as? Map<String, Map<String, Any?>>
            ?: throw GradleException("BRAND_FILE has no apps.")
        val packagePattern = Regex("^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)+$")
        val labelPattern = Regex("^[A-Za-z0-9 &'.-]{1,30}$")
        upskaleApps.mapValues { (flavor, _) ->
            val app = apps[flavor] ?: throw GradleException("BRAND_FILE has no $flavor app.")
            val id = app["applicationId"] as? String ?: ""
            val label = app["name"] as? String ?: ""
            if (!packagePattern.matches(id) || id.startsWith("za.co.onln")) {
                throw GradleException("BRAND_FILE: $flavor's applicationId is not a package name of its own.")
            }
            if (!labelPattern.matches(label)) {
                throw GradleException("BRAND_FILE: $flavor's name is not a plain name of 30 characters or fewer.")
            }
            AppIdentity(id, label, app["enabled"] == true)
        }
    }
    ?: upskaleApps

// A label goes into the manifest as it is: the manifest merger escapes a
// placeholder's value itself (escaping here too showed "Joe&apos;s"), and the
// kit's names only hold letters, digits, spaces and & ' . -

// local.properties first (gitignored, per-developer), then -PMAPS_API_KEY on
// the command line, then empty - which keeps the build working without a key.
//
// **The key must permit this app's own package.** An Android Maps key is
// normally restricted to an applicationId plus a signing certificate, and this
// app is za.co.onln.core while the customer app is za.co.tiptap.delivery. The
// same key string in both files still renders blank tiles here until this
// package is added to the key's restrictions.
val mapsApiKey: String = localProperties.getProperty("MAPS_API_KEY")
    ?: (project.findProperty("MAPS_API_KEY") as String?)
    ?: ""

android {
    namespace = "za.co.onln.onln_core"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // flutter_local_notifications uses java.time, which minSdk 21 does not
        // have. Desugaring back-ports it rather than raising minSdk and
        // dropping every Android 5 and 6 tablet a shop already owns — which is
        // the kind of device this app is most likely to be running on.
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // The published identity. Deliberately not the Kotlin `namespace` above,
        // which stays as generated so MainActivity does not have to move.
        applicationId = "za.co.onln.core"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // Resolved above from android/local.properties (gitignored) or
        // -PMAPS_API_KEY. Empty is survivable: the delivery map degrades to the
        // address and the external-navigation button, which is what this app
        // did before the map existed.
        manifestPlaceholders["MAPS_API_KEY"] = mapsApiKey
    }

    signingConfigs {
        create("release") {
            if (keystoreProperties.isEmpty) {
                // Fails the release build outright rather than silently
                // falling back to the debug key, which is what used to
                // happen here — a release-signed build that Android would
                // not actually accept as an update to itself. `flutter run
                // --debug`/`flutter test` never reach this block, so
                // day-to-day development is unaffected.
                throw GradleException(
                    "android/key.properties is missing. A release build " +
                    "needs the signing key — see this project's own " +
                    "release-signing setup for how it was generated, or " +
                    "ask whoever holds it for a copy of key.properties " +
                    "and the .jks it points at."
                )
            }
            // rootProject, not file() alone: this block lives in
            // android/app/build.gradle.kts, but storeFile in key.properties
            // is written relative to android/ — the same directory
            // key.properties itself was just loaded from above.
            storeFile = rootProject.file(keystoreProperties.getProperty("storeFile"))
            storePassword = keystoreProperties.getProperty("storePassword")
            keyAlias = keystoreProperties.getProperty("keyAlias")
            keyPassword = keystoreProperties.getProperty("keyPassword")
        }
    }

    // **Four apps from one codebase**: Upskale Manager (the till and the
    // owner's screens), Upskale Kitchen (the ticket board), Upskale
    // Coordinator (several shops' order queues) and Upskale Driver (jobs
    // only). Dart reads which one it is from `appFlavor` - see
    // lib/core/edition.dart. Each has its own launcher icons in
    // src/<flavor>/res, laid over main's (generated by
    // upskaleapp/scripts/generate-manager-icons.mjs <flavor>).
    // `manager` keeps the original identity so existing installs keep
    // updating; the default flavor is set in pubspec.yaml.
    flavorDimensions += "app"
    productFlavors {
        create("manager") {
            dimension = "app"
            applicationId = appIdentities.getValue("manager").applicationId
            manifestPlaceholders["appLabel"] = appIdentities.getValue("manager").label
            manifestPlaceholders["pairingScheme"] = "upskalemanager"
            manifestPlaceholders["pairingHost"] = "pair"
        }
        // A kitchen screen and a coordinator's device pair with the same code
        // a till does, so they answer the same link (upskalemanager://pair):
        // with more than one of these apps installed, Android asks which.
        create("kitchen") {
            dimension = "app"
            applicationId = appIdentities.getValue("kitchen").applicationId
            manifestPlaceholders["appLabel"] = appIdentities.getValue("kitchen").label
            manifestPlaceholders["pairingScheme"] = "upskalemanager"
            manifestPlaceholders["pairingHost"] = "pair"
        }
        create("coordinator") {
            dimension = "app"
            applicationId = appIdentities.getValue("coordinator").applicationId
            manifestPlaceholders["appLabel"] = appIdentities.getValue("coordinator").label
            manifestPlaceholders["pairingScheme"] = "upskalemanager"
            manifestPlaceholders["pairingHost"] = "pair"
        }
        create("driver") {
            dimension = "app"
            applicationId = appIdentities.getValue("driver").applicationId
            manifestPlaceholders["appLabel"] = appIdentities.getValue("driver").label
            // Drivers do not pair: they join a business with its public code
            // (upskaledriver://join/<code>) and apply. See join_client.dart.
            manifestPlaceholders["pairingScheme"] = "upskaledriver"
            manifestPlaceholders["pairingHost"] = "join"
        }
    }

    // A custom build's launcher icons (tool/brand/apply.mjs writes them to
    // build/brand/res/<app>) go in the app's per-build-type source sets,
    // which Android ranks above the flavor's own, so they replace Upskale's
    // without a committed file changing.
    if (!System.getenv("BRAND_FILE").isNullOrBlank()) {
        appIdentities.keys.forEach { flavor ->
            val overlay = rootProject.file("../build/brand/res/$flavor")
            if (overlay.exists()) {
                listOf("Release", "Debug").forEach { type ->
                    sourceSets.maybeCreate("$flavor$type").res.srcDir(overlay)
                }
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
        }
    }

    // **Google Play builds leave the self-updater out.** Outside Play the
    // apps update themselves from Upskale (lib/core/updates); Play forbids
    // that and updates them itself. `UPSKALE_STORE=play` in the environment
    // lays src/play's manifest (which removes the updater's permissions and
    // receivers) over the release build - see scripts/build_play.sh.
    if (System.getenv("UPSKALE_STORE") == "play") {
        sourceSets.getByName("release").manifest.srcFile("src/play/AndroidManifest.xml")
    }
}

// A custom build makes only the apps its brand kit switched on.
androidComponents {
    beforeVariants { variant ->
        val flavor = variant.productFlavors.firstOrNull { it.first == "app" }?.second
        if (flavor != null && appIdentities[flavor]?.enabled == false) variant.enable = false
    }
}

dependencies {
    // Pinned: the version is dictated by what AGP expects, not by us, and a
    // floating one turns an AGP bump into a mystery build failure.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

// **The newer apps have no Firebase registration until somebody adds one.**
// google-services fails the whole build for a package its JSON does not list,
// and only za.co.onln.core is certain to be in android/app/google-services.json.
// Until a flavor's package is, that flavor skips the step and runs the way
// main.dart already allows for: no push, nothing else lost. Once the Firebase
// project has an Android app for the package, download google-services.json
// again and this switches itself off for it.
//
// A custom build brings its own Firebase project's file (copied in by
// scripts/build_brand.sh from GOOGLE_SERVICES_JSON_PATH) or none, and the same
// rule then covers all four of its packages.
val googleServicesFile = System.getenv("GOOGLE_SERVICES_JSON_PATH")
    ?.takeIf { it.isNotBlank() }?.let { file(it) }
    ?: file("google-services.json")
val googleServices = if (googleServicesFile.exists()) googleServicesFile.readText() else ""
appIdentities.mapKeys { (flavor, _) -> flavor.replaceFirstChar { it.uppercase() } }
    .mapValues { (_, app) -> app.applicationId }
    .forEach { (flavor, packageName) ->
    if (!googleServices.contains("\"$packageName\"")) {
        tasks.configureEach {
            // Crashlytics' mapping upload reads the app id the Google
            // Services step writes, so it goes with it.
            if ((name.startsWith("process$flavor") && name.endsWith("GoogleServices")) ||
                (name.startsWith("uploadCrashlyticsMappingFile$flavor"))) {
                enabled = false
            }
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
