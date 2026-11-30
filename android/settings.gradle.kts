// Google's mirror of Maven Central comes first: it's faster, and repo.maven.apache.org can return
// intermittent 404s behind some proxies. Maven Central itself is still the fallback.
val centralMirror = "https://maven-central.storage-download.googleapis.com/maven2/"

pluginManagement {
    repositories {
        maven("https://maven-central.storage-download.googleapis.com/maven2/")
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        maven(centralMirror)
        google()
        mavenCentral()
    }
}

rootProject.name = "dime-android"
include(":app")
