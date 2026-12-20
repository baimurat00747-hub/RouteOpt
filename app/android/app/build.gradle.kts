plugins {
    id("com.android.application")

    id("dev.flutter.flutter-gradle-plugin")
}



val distributionSigning = listOf(
    "TRAFFIC_ANDROID_KEYSTORE",
    "TRAFFIC_ANDROID_KEYSTORE_PASSWORD",
    "TRAFFIC_ANDROID_KEY_ALIAS",
    "TRAFFIC_ANDROID_KEY_PASSWORD",
).associateWith { System.getenv(it)?.takeIf(String::isNotBlank) }
val hasDistributionSigning = distributionSigning.values.all { it != null }

android {
    namespace = "kz.routeopt.navigation.traffic_router"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {

        applicationId = "kz.routeopt.navigation.traffic_router"


        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasDistributionSigning) {
            create("distribution") {
                storeFile = file(distributionSigning.getValue("TRAFFIC_ANDROID_KEYSTORE")!!)
                storePassword = distributionSigning.getValue("TRAFFIC_ANDROID_KEYSTORE_PASSWORD")
                keyAlias = distributionSigning.getValue("TRAFFIC_ANDROID_KEY_ALIAS")
                keyPassword = distributionSigning.getValue("TRAFFIC_ANDROID_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            if (hasDistributionSigning) {
                signingConfig = signingConfigs.getByName("distribution")
            }
        }
    }
}

gradle.taskGraph.whenReady {
    val releaseArtifactRequested = allTasks.any {
        it.project == project && it.name.contains("Release") &&
            listOf("assemble", "bundle", "package", "install", "sign", "validateSigning").any(it.name::startsWith)
    }
    if (releaseArtifactRequested && !hasDistributionSigning) {
        throw GradleException(
            "Release signing requires TRAFFIC_ANDROID_KEYSTORE, " +
                "TRAFFIC_ANDROID_KEYSTORE_PASSWORD, TRAFFIC_ANDROID_KEY_ALIAS and " +
                "TRAFFIC_ANDROID_KEY_PASSWORD. Configure them outside Git."
        )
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
