package com.seshasai.astra

import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * MainActivity with volume button interception for DeafBlind accessibility
 * 
 * This intercepts volume up button presses to trigger recording
 * instead of changing system volume.
 */
class MainActivity : FlutterActivity() {
    
    companion object {
        private const val METHOD_CHANNEL = "astra/hardware_buttons"
        private const val EVENT_CHANNEL = "astra/hardware_buttons_events"
    }
    
    private var eventSink: EventChannel.EventSink? = null
    private var isVolumeUpPressed = false
    
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        
        // Method channel for direct calls
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "isInterceptionEnabled" -> result.success(true)
                else -> result.notImplemented()
            }
        }
        
        // Event channel for streaming button events
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                    android.util.Log.d("Astra", "Volume button event channel connected")
                }
                
                override fun onCancel(arguments: Any?) {
                    eventSink = null
                    android.util.Log.d("Astra", "Volume button event channel disconnected")
                }
            }
        )
    }
    
    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (keyCode == KeyEvent.KEYCODE_VOLUME_UP) {
            if (!isVolumeUpPressed) {
                isVolumeUpPressed = true
                android.util.Log.d("Astra", "Volume UP pressed (intercepted)")
                
                // Send event to Flutter
                eventSink?.success(mapOf(
                    "button" to "volume_up",
                    "action" to "down",
                    "timestamp" to System.currentTimeMillis()
                ))
            }
            // Return true to consume the event (prevent volume change)
            return true
        }
        return super.onKeyDown(keyCode, event)
    }
    
    override fun onKeyUp(keyCode: Int, event: KeyEvent?): Boolean {
        if (keyCode == KeyEvent.KEYCODE_VOLUME_UP) {
            if (isVolumeUpPressed) {
                isVolumeUpPressed = false
                android.util.Log.d("Astra", "Volume UP released (intercepted)")
                
                // Send event to Flutter
                eventSink?.success(mapOf(
                    "button" to "volume_up",
                    "action" to "up",
                    "timestamp" to System.currentTimeMillis()
                ))
            }
            // Return true to consume the event (prevent volume change)
            return true
        }
        return super.onKeyUp(keyCode, event)
    }
}
