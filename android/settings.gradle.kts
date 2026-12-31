pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
    plugins {
        id("com.android.application") version "8.10.1"
        id("org.jetbrains.kotlin.android") version "2.0.0"
        id("org.jetbrains.kotlin.jvm") version "2.0.0"
        id("org.jetbrains.kotlin.plugin.compose") version "2.0.0"
        id("org.jetbrains.compose") version "1.6.11"
        id("org.jetbrains.kotlin.plugin.serialization") version "2.0.0"
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}
rootProject.name = "ClipShare"
// This import also contains a legacy Groovy root file; use the release Kotlin build.
rootProject.buildFileName = "build.gradle.kts"
include(":app")
include(":desktop-app")
project(":desktop-app").projectDir = file("../desktop-kmp")
