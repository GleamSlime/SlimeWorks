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

// 老插件（如 desktop_drop 0.5.0）把 compileSdk 写死为 33，而它依赖的 androidx 库
// 要求编译 SDK >=34，AGP 9 的 checkReleaseAarMetadata 会直接失败。
// 统一抬到 Flutter 当前 compileSdk（36），避免为一个旧插件升级依赖链。
// 注意要在子工程评估阶段修改：compileSdk 被读取后再设置会报 too late。
fun Project.raiseAndroidCompileSdk() {
    when (val androidExtension = extensions.findByName("android")) {
        is com.android.build.api.dsl.LibraryExtension -> {
            if ((androidExtension.compileSdk ?: 0) < 36) androidExtension.compileSdk = 36
        }
        is com.android.build.api.dsl.ApplicationExtension -> {
            if ((androidExtension.compileSdk ?: 0) < 36) androidExtension.compileSdk = 36
        }
    }
}

subprojects {
    // :app 会被上面的 evaluationDependsOn 提前评估，且它本身就是 36，跳过
    if (name == "app") return@subprojects
    // 已经评估过的工程无法再注册 afterEvaluate，立即修改
    if (state.executed) raiseAndroidCompileSdk() else afterEvaluate { raiseAndroidCompileSdk() }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
