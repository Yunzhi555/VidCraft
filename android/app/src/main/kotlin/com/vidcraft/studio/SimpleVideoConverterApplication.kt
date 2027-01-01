package com.vidcraft.studio

import android.app.Application
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugins.GeneratedPluginRegistrant

/** 无广告、无统计 SDK 的二次开发版 Application：仅缓存 FlutterEngine 供后台转码保活。 */
class SimpleVideoConverterApplication : Application() {

    private var mainFlutterEngine: FlutterEngine? = null

    companion object {
        private const val TAG = "VidCraftApp"
        const val MAIN_ENGINE_ID = "main_engine"
    }

    fun getMainFlutterEngine(): FlutterEngine {
        mainFlutterEngine?.let { return it }

        val engine = FlutterEngine(this)
        GeneratedPluginRegistrant.registerWith(engine)

        engine.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint.createDefault()
        )
        FlutterEngineCache.getInstance().put(MAIN_ENGINE_ID, engine)
        mainFlutterEngine = engine
        Log.d(TAG, "Main FlutterEngine created and cached")
        return engine
    }
}
