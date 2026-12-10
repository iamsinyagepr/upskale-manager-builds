allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    // Registered BEFORE evaluationDependsOn below, which forces these projects
    // to evaluate - afterEvaluate on an already-evaluated project throws.
    //
    // Raises compileSdk for any plugin that pins an old one. Such a plugin
    // fails in its OWN module, where neither the app's compileSdk nor pubspec
    // can reach it - which is why this has to reach in from the root build.
    //
    // No plugin here needs it today: geocoding_android 3.3.1 did, hardcoding
    // `compileSdk 33` while pulling in androidx.fragment 1.7 which refuses
    // anything below 34, and 5.1.0 compiles against 36. Kept because the
    // customer app is still on the 3.x line and carries the same block, and
    // because the next plugin to pin an old compileSdk should be a log line
    // rather than a failed build. It announces itself when it fires.
    //
    // Reflection because AGP is applied from settings.gradle.kts, so its types
    // are not on the root buildscript classpath.
    afterEvaluate {
        val android = extensions.findByName("android")
        if (android != null) {
            runCatching {
                val current = android.javaClass
                    .getMethod("getCompileSdkVersion")
                    .invoke(android) as String?
                val level = current?.removePrefix("android-")?.toIntOrNull()
                if (level != null && level < 34) {
                    android.javaClass
                        .getMethod("setCompileSdkVersion", Int::class.javaPrimitiveType)
                        .invoke(android, 36)
                    logger.lifecycle(
                        "Raised ${project.name} compileSdk from $level to 36",
                    )
                }
            }.onFailure {
                logger.warn(
                    "Could not adjust compileSdk for ${project.name}: ${it.message}",
                )
            }
        }
    }

    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
