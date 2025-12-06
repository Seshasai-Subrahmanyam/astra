import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:vibration/vibration.dart';

/// Service to handle hardware volume button events for DeafBlind accessibility
/// Uses native Android code to intercept volume buttons and prevent volume changes
/// 
/// Features:
/// - Intercepts volume up button (prevents volume change)
/// - Detects both press (down) and release (up) events
/// - Implements long press detection (3 seconds)
/// - Haptic feedback for countdown (DeafBlind users)
/// - Triggers recording after long press
class HardwareButtonService {
  static const EventChannel _eventChannel = EventChannel('astra/hardware_buttons_events');
  
  StreamSubscription? _subscription;
  
  /// Callbacks for volume button events
  VoidCallback? onVolumeUpPressed;
  VoidCallback? onVolumeUpReleased;
  VoidCallback? onLongPressStart;  // After 3 seconds hold
  VoidCallback? onLongPressEnd;
  
  /// Callback for showing countdown overlay
  void Function(int secondsRemaining)? onCountdownUpdate;
  
  /// Track volume button state
  DateTime? _volumeUpPressTime;
  Timer? _longPressTimer;
  Timer? _countdownTimer;
  bool _isLongPressing = false;
  bool _isWaitingForLongPress = false;
  
  /// Configuration - 2 second hold to start recording
  static const Duration longPressDuration = Duration(seconds: 2);
  
  /// Haptic configuration
  static const int _hapticPulseDuration = 100;  // ms per pulse
  static const int _hapticPulseGap = 150;       // ms between pulses
  static const int _hapticRecordingStart = 500; // ms for recording start
  
  bool get isLongPressing => _isLongPressing;
  bool get isWaitingForLongPress => _isWaitingForLongPress;

  /// Initialize the hardware volume button listener
  Future<void> initialize() async {
    debugPrint('🔘 Initializing hardware volume button service (native)...');
    
    try {
      // Listen for volume button events from native Android code
      _subscription = _eventChannel.receiveBroadcastStream().listen(
        _handleNativeButtonEvent,
        onError: (error) {
          debugPrint('❌ Volume button error: $error');
        },
      );
      debugPrint('✅ Hardware volume button service initialized (native interception)');
    } catch (e) {
      debugPrint('⚠️ Hardware volume buttons not available: $e');
      // Fallback: Will use on-screen button instead
    }
  }

  /// Handle button events from native Android code
  void _handleNativeButtonEvent(dynamic event) {
    if (event is! Map) return;
    
    final button = event['button'] as String?;
    final action = event['action'] as String?;
    
    debugPrint('🔘 Native button event: button=$button, action=$action');
    
    if (button == 'volume_up') {
      if (action == 'down') {
        _onVolumeUpDown();
      } else if (action == 'up') {
        _onVolumeUpUp();
      }
    }
  }
  
  /// Play haptic feedback pulses for countdown
  /// 3 seconds = 3 pulses, 2 seconds = 2 pulses, 1 second = 1 pulse
  Future<void> _playCountdownHaptic(int secondsRemaining) async {
    debugPrint('📳 Playing haptic for $secondsRemaining seconds');
    
    try {
      // Check if device supports vibration
      final bool? hasVibratorResult = await Vibration.hasVibrator();
      final hasVibrator = hasVibratorResult == true;
      
      if (!hasVibrator) {
        // Fallback to system haptic
        for (int i = 0; i < secondsRemaining; i++) {
          HapticFeedback.mediumImpact();
          if (i < secondsRemaining - 1) {
            await Future.delayed(Duration(milliseconds: _hapticPulseGap));
          }
        }
        return;
      }
      
      // Create vibration pattern: [pause, vibrate, pause, vibrate, ...]
      // For 3 pulses: [0, 100, 150, 100, 150, 100]
      final List<int> pattern = [0]; // Start immediately
      for (int i = 0; i < secondsRemaining; i++) {
        pattern.add(_hapticPulseDuration); // Vibrate
        if (i < secondsRemaining - 1) {
          pattern.add(_hapticPulseGap); // Gap between pulses
        }
      }
      
      await Vibration.vibrate(pattern: pattern);
    } catch (e) {
      debugPrint('⚠️ Haptic error: $e');
      // Fallback to system haptic
      HapticFeedback.mediumImpact();
    }
  }
  
  /// Play haptic for recording start (long vibration)
  Future<void> _playRecordingStartHaptic() async {
    debugPrint('📳 Playing recording start haptic');
    
    try {
      final bool? hasVibratorResult = await Vibration.hasVibrator();
      final hasVibrator = hasVibratorResult == true;
      
      if (hasVibrator) {
        await Vibration.vibrate(duration: _hapticRecordingStart);
      } else {
        HapticFeedback.heavyImpact();
      }
    } catch (e) {
      debugPrint('⚠️ Haptic error: $e');
      HapticFeedback.heavyImpact();
    }
  }

  /// Called when volume up button is pressed down
  void _onVolumeUpDown() {
    // If we're already in long press mode or recording, ignore
    if (_isLongPressing) {
      debugPrint('⚠️ Already in long press mode, ignoring');
      return;
    }
    
    debugPrint('🔊 Volume UP pressed - Starting countdown');
    _volumeUpPressTime = DateTime.now();
    _isWaitingForLongPress = true;
    
    onVolumeUpPressed?.call();
    
    // Initial haptic feedback (3 pulses for 3 seconds)
    int secondsRemaining = longPressDuration.inSeconds;
    _playCountdownHaptic(secondsRemaining);
    onCountdownUpdate?.call(secondsRemaining);
    
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      secondsRemaining--;
      if (secondsRemaining > 0) {
        debugPrint('⏱️ Countdown: $secondsRemaining');
        // Play haptic pulses equal to seconds remaining
        _playCountdownHaptic(secondsRemaining);
        onCountdownUpdate?.call(secondsRemaining);
      } else {
        timer.cancel();
      }
    });
    
    // Start long press timer - triggers after 3 seconds
    _longPressTimer?.cancel();
    _longPressTimer = Timer(longPressDuration, () {
      if (_isWaitingForLongPress && _volumeUpPressTime != null) {
        debugPrint('⏱️ Long press detected (${longPressDuration.inSeconds}s)! Starting recording...');
        _isLongPressing = true;
        _isWaitingForLongPress = false;
        _countdownTimer?.cancel();
        
        // Play recording start haptic (long vibration)
        _playRecordingStartHaptic();
        
        onLongPressStart?.call();
      }
    });
  }

  /// Called when volume up button is released
  void _onVolumeUpUp() {
    debugPrint('🔊 Volume UP released');
    
    // If we were waiting for long press but released early - cancel
    if (_isWaitingForLongPress) {
      debugPrint('❌ Released before 3 seconds - cancelling');
      _volumeUpPressTime = null;
      _longPressTimer?.cancel();
      _countdownTimer?.cancel();
      _isWaitingForLongPress = false;
      onVolumeUpReleased?.call();
    }
    // If we were in long press mode (recording started), just note the release
    else if (_isLongPressing) {
      debugPrint('📹 Button released during recording - recording continues');
      // Recording continues, button release doesn't stop it
    }
  }

  /// Cancel long press detection (call from UI to cancel)
  void cancelLongPress() {
    debugPrint('❌ Long press cancelled by user');
    _volumeUpPressTime = null;
    _longPressTimer?.cancel();
    _countdownTimer?.cancel();
    _isWaitingForLongPress = false;
    
    if (_isLongPressing) {
      _isLongPressing = false;
      onLongPressEnd?.call();
    }
    
    onVolumeUpReleased?.call();
  }

  /// Simulate volume button long press (for on-screen button fallback)
  void simulateLongPressStart() {
    debugPrint('📱 Simulated long press START');
    _isLongPressing = true;
    _isWaitingForLongPress = false;
    onLongPressStart?.call();
  }

  /// Simulate volume button release
  void simulateLongPressEnd() {
    debugPrint('📱 Simulated long press END');
    _isLongPressing = false;
    _isWaitingForLongPress = false;
    onLongPressEnd?.call();
  }

  /// Reset state after recording completes
  void resetState() {
    debugPrint('🔄 Resetting hardware button state');
    _volumeUpPressTime = null;
    _longPressTimer?.cancel();
    _countdownTimer?.cancel();
    _isLongPressing = false;
    _isWaitingForLongPress = false;
  }

  /// Dispose resources
  void dispose() {
    _subscription?.cancel();
    _longPressTimer?.cancel();
    _countdownTimer?.cancel();
    _volumeUpPressTime = null;
    _isLongPressing = false;
    _isWaitingForLongPress = false;
  }
}

