package com.akuma.fluxseek

import android.app.Application
import android.util.Log
import com.google.firebase.FirebaseApp
import com.google.firebase.crashlytics.FirebaseCrashlytics

class FluxseekApplication : Application() {

    companion object {
        private const val TAG = "FluxseekApplication"

        @Volatile
        private var appInstance: FluxseekApplication? = null

        /**
         * 设置 Crashlytics 开关。
         * 首次开启时才延迟初始化 Firebase，避免未开启或在首帧前阻塞主线程。
         */
        @Synchronized
        fun setCrashlytics(enable: Boolean) {
            val app = appInstance ?: return
            try {
                if (enable) {
                    // 延迟初始化：只在用户开启且首帧后由 Dart 侧显式触发时初始化 Firebase
                    val initialized = FirebaseApp.getApps(app).isNotEmpty() ||
                        FirebaseApp.initializeApp(app) != null
                    if (initialized) {
                        FirebaseCrashlytics.getInstance().setCrashlyticsCollectionEnabled(true)
                    } else {
                        Log.w(TAG, "FirebaseApp unavailable; skipping Crashlytics enable")
                    }
                } else {
                    // Firebase 已初始化时才操作，未初始化则无需处理
                    if (FirebaseApp.getApps(app).isNotEmpty()) {
                        FirebaseCrashlytics.getInstance().setCrashlyticsCollectionEnabled(false)
                    }
                }
            } catch (e: Throwable) {
                Log.w(TAG, "Failed to configure Crashlytics (enable=$enable): ${e.message}", e)
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        appInstance = this
        // 不在此处调用 WebView.setWebContentsDebuggingEnabled(...) 或初始化 Firebase：
        // 1. Release 下 WebView 调试默认关闭，提前调用会在首帧前拉起 Chromium WebView 进程（+100~300ms）
        // 2. Firebase/Crashlytics 由首帧后按用户配置延迟初始化
    }
}
