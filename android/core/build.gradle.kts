import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    alias(libs.plugins.kotlin.jvm)
}

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}
kotlin {
    compilerOptions { jvmTarget = JvmTarget.JVM_17 }
}

dependencies {
    api(libs.serialization)
    testImplementation(libs.junit)
}

// The word lists are shared by every implementation and packed into the jar.
tasks.processResources {
    from(rootDir.resolve("../core/fixtures/words.json")) { into("app/grove/core") }
}

tasks.test {
    // The shared fixtures judge every implementation: grove/core/fixtures.
    val fixtures = rootDir.resolve("../core/fixtures")
    inputs.files(fileTree(fixtures)).withPathSensitivity(PathSensitivity.RELATIVE)
    systemProperty("grove.fixtures", fixtures.path)
    systemProperty("grove.mac", rootDir.resolve("../core/dev-mac.mjs").path)
    maxParallelForks = 1
    maxHeapSize = "512m"
}
