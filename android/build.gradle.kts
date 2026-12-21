import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import org.jetbrains.kotlin.gradle.tasks.KotlinJvmCompile

allprojects {
    repositories {
        google()
        mavenCentral()
        maven { url = uri("https://jitpack.io") }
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

// Gradle 9 与 compileSdk 37 (android-37.0) 下的 cargokit 兼容桥接
apply(from = rootProject.file("cargokit-gradle9-compat.gradle"))

// 部分插件仅根据 AGP 版本判断内置 Kotlin 是否可用，忽略应用显式关闭它。
// 当 android.builtInKotlin=false 且子库含 Kotlin 源码时，自动补齐 KGP。
subprojects {
    plugins.withId("com.android.library") {
        if (providers.gradleProperty("android.builtInKotlin").orNull == "false" &&
            !fileTree("src").matching { include("**/*.kt") }.isEmpty
        ) {
            pluginManager.apply("org.jetbrains.kotlin.android")
        }
    }
}

subprojects {
    afterEvaluate {
        if (plugins.hasPlugin("com.android.library")) {
            val libraryExtension =
                extensions.getByType(com.android.build.api.dsl.LibraryExtension::class.java)
            val appCompileSdk = rootProject.project(":app")
                .extensions.getByType(com.android.build.api.dsl.ApplicationExtension::class.java)
                .compileSdk ?: 36
            if ((libraryExtension.compileSdk ?: 0) < appCompileSdk) {
                libraryExtension.compileSdk = appCompileSdk
            }
            if (name == "flutter_avif_android") {
                // flutter_avif_android 3.1.0 同时包含同包同名的 FlutterAvifPlugin.java 与
                // 未使用的 FlutterAvifPlugin.kt，AGP 9 启用 Kotlin 编译时会触发重复声明。
                tasks.withType(KotlinJvmCompile::class.java).configureEach {
                    enabled = false
                }
            } else {
                tasks.withType(KotlinJvmCompile::class.java).configureEach {
                    val target = runCatching {
                        libraryExtension.compileOptions.targetCompatibility
                    }.getOrNull() ?: return@configureEach
                    val normalizedTarget =
                        if (target < JavaVersion.VERSION_1_8) "1.8" else target.toString()
                    compilerOptions {
                        jvmTarget.set(JvmTarget.fromTarget(normalizedTarget))
                    }
                }
            }
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
