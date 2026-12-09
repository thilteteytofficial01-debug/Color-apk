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
    project.evaluationDependsOn(":app")
}

// file_picker v11+ 跳过 `apply plugin: 'org.jetbrains.kotlin.android'`
// （AGP >= 9 时赌 AGP 内置 Kotlin），但本工具链（AGP 9.1.1）里它的 .kt
// 源码因此根本不编译 → :app 的 GeneratedPluginRegistrant 报
// "cannot find symbol FilePickerPlugin"。显式补 apply：按**类**而非 id，
// 避免 file_picker 自己 buildscript 里的 kotlin 1.8.22 类路径抢先解析；
// 插件在项目脚本前后应用皆可（任务执行前生效即可），且与内置 Kotlin
// 若同时存在也是幂等。jvmTarget 对齐该模块 compileOptions 的 Java 17。
subprojects {
    if (project.name == "file_picker") {
        project.plugins.apply(
            org.jetbrains.kotlin.gradle.plugin.KotlinAndroidPluginWrapper::class.java
        )
        project.tasks
            .withType(org.jetbrains.kotlin.gradle.tasks.KotlinCompile::class.java)
            .configureEach {
                compilerOptions.jvmTarget.set(
                    org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
                )
            }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
