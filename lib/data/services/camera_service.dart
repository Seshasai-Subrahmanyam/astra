import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../../core/constants/app_constants.dart';
import '../../core/errors/exceptions.dart';

/// Image processing params for isolate
class _ImageProcessParams {
  final Uint8List bytes;
  final int targetWidth;
  final int quality;

  const _ImageProcessParams({
    required this.bytes,
    this.targetWidth = 512,  // Larger for better recognition
    this.quality = 85,       // Higher quality for accuracy
  });
}

/// Process image in isolate for performance
Future<Uint8List> _processImageIsolate(_ImageProcessParams params) async {
  final decoded = img.decodeImage(params.bytes);
  if (decoded == null) throw Exception('Failed to decode image');
  
  // Resize maintaining aspect ratio
  final resized = img.copyResize(
    decoded, 
    width: params.targetWidth,
    interpolation: img.Interpolation.linear,  // Better quality resize
  );
  
  // Encode as high quality JPEG
  final jpeg = img.encodeJpg(resized, quality: params.quality);
  return Uint8List.fromList(jpeg);
}

/// Service for handling camera operations
/// NEW: Supports video recording for scene analysis
/// OPTIMIZED for DeafBlind accessibility
class CameraService {
  CameraController? _controller;
  List<CameraDescription>? _cameras;
  StreamController<Uint8List>? _frameStreamController;
  bool _isCapturing = false;
  Timer? _captureTimer;
  
  /// Track if a frame is being processed - prevents overlapping
  bool _isProcessingFrame = false;
  
  /// Completer to signal when scene analysis is complete
  Completer<void>? _sceneCompleter;
  
  /// Last analysis completion time
  DateTime? _lastCompletionTime;
  
  /// Video recording state
  bool _isRecording = false;
  String? _currentVideoPath;
  Timer? _recordingTimer;
  DateTime? _recordingStartTime;

  CameraController? get controller => _controller;
  bool get isInitialized => _controller?.value.isInitialized ?? false;
  Stream<Uint8List>? get frameStream => _frameStreamController?.stream;
  bool get isProcessing => _isProcessingFrame;
  bool get isRecording => _isRecording;
  String? get currentVideoPath => _currentVideoPath;

  /// Initialize the camera
  Future<CameraController> initializeCamera() async {
    try {
      _cameras = await availableCameras();
      if (_cameras == null || _cameras!.isEmpty) {
        throw AstraCameraException(message: 'No cameras available on device');
      }

      // Use the back camera
      final backCamera = _cameras!.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.back,
        orElse: () => _cameras!.first,
      );

      _controller = CameraController(
        backCamera,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );

      await _controller!.initialize();

      return _controller!;
    } on AstraCameraException {
      rethrow;
    } catch (e) {
      throw AstraCameraException(message: 'Failed to initialize camera: $e');
    }
  }

  /// Capture and process a single image (optimized for DeafBlind assistance)
  Future<Uint8List> captureImage() async {
    if (_controller == null || !_controller!.value.isInitialized) {
      throw AstraCameraException(message: 'Camera not initialized');
    }

    try {
      final XFile file = await _controller!.takePicture();
      final bytes = await file.readAsBytes();
      
      debugPrint('📷 Captured raw image: ${bytes.length} bytes');

      // Process image in isolate for smooth UI
      final processed = await compute(
        _processImageIsolate,
        _ImageProcessParams(
          bytes: bytes,
          targetWidth: 512,  // Good balance for vision models
          quality: 85,       // Higher quality for better recognition
        ),
      );
      
      debugPrint('🖼️ Processed image: ${processed.length} bytes');

      return processed;
    } on AstraCameraException {
      rethrow;
    } catch (e) {
      debugPrint('❌ Capture error: $e');
      throw AstraCameraException(message: 'Capture failed: $e');
    }
  }

  /// Signal that current scene analysis is complete
  /// Call this from BLoC when analysis finishes
  void markSceneComplete() {
    _isProcessingFrame = false;
    _lastCompletionTime = DateTime.now();
    _sceneCompleter?.complete();
    _sceneCompleter = null;
    debugPrint('📸 Scene marked complete - ready for next frame');
  }
  
  /// Mark that processing has started
  void markProcessingStarted() {
    _isProcessingFrame = true;
    _sceneCompleter = Completer<void>();
  }

  /// Start capturing frames with scene completion synchronization
  /// Only sends next frame AFTER previous scene analysis completes
  Future<void> startFrameCapture({
    Duration? interval,
  }) async {
    if (_isCapturing) return;
    if (_controller == null || !_controller!.value.isInitialized) {
      throw AstraCameraException(message: 'Camera not initialized');
    }

    final captureInterval = interval ?? VisionConfig.analysisInterval;
    
    _frameStreamController = StreamController<Uint8List>.broadcast();
    _isCapturing = true;
    _isProcessingFrame = false;
    _lastCompletionTime = DateTime.now();

    debugPrint('🎥 Starting frame capture with ${captureInterval.inSeconds}s interval');

    _captureTimer = Timer.periodic(captureInterval, (timer) async {
      if (!_isCapturing) {
        timer.cancel();
        return;
      }

      // CRITICAL: Wait for previous scene to complete
      if (_isProcessingFrame) {
        debugPrint('⏳ Waiting for previous scene to complete...');
        // Wait for completion or timeout (max 10 seconds)
        try {
          await _sceneCompleter?.future.timeout(
            const Duration(seconds: 10),
            onTimeout: () {
              debugPrint('⚠️ Scene timeout - forcing reset');
              _isProcessingFrame = false;
            },
          );
        } catch (_) {
          _isProcessingFrame = false;
        }
      }

      // Check minimum gap between analyses
      final now = DateTime.now();
      if (_lastCompletionTime != null) {
        final elapsed = now.difference(_lastCompletionTime!);
        if (elapsed < const Duration(seconds: 1)) {
          debugPrint('⏸️ Too soon since last analysis - skipping');
          return;
        }
      }

      // Start processing new frame
      _isProcessingFrame = true;
      _sceneCompleter = Completer<void>();
      
      try {
        debugPrint('📷 Capturing new frame...');
        final imageBytes = await captureImage();
        _frameStreamController?.add(imageBytes);
      } catch (e) {
        debugPrint('Frame capture error: $e');
        _isProcessingFrame = false;
        _sceneCompleter?.complete();
        _sceneCompleter = null;
      }
    });
  }

  /// Stop capturing frames
  Future<void> stopFrameCapture() async {
    debugPrint('🛑 Stopping frame capture');
    _isCapturing = false;
    _captureTimer?.cancel();
    _captureTimer = null;
    _isProcessingFrame = false;
    _sceneCompleter?.complete();
    _sceneCompleter = null;
    await _frameStreamController?.close();
    _frameStreamController = null;
  }

  /// Dispose camera resources
  Future<void> dispose() async {
    await stopFrameCapture();
    await stopRecording();
    await _controller?.dispose();
    _controller = null;
    _lastCompletionTime = null;
  }

  // ============================================
  // VIDEO RECORDING METHODS (NEW)
  // For volume button triggered scene analysis
  // Now with multi-frame capture for better accuracy
  // ============================================

  /// Get recording duration in seconds
  int get recordingDurationSeconds {
    if (_recordingStartTime == null) return 0;
    return DateTime.now().difference(_recordingStartTime!).inSeconds;
  }

  /// Callback for when recording auto-completes
  VoidCallback? _onRecordingCompleteCallback;
  
  /// Captured frames during recording (for multi-frame analysis)
  final List<Uint8List> _capturedFrames = [];
  Timer? _frameCaptureTimer;
  
  /// Number of frames to capture during recording
  /// Reduced to 2 frames to prevent memory issues and crashes
  static const int _framesToCapture = 2;
  
  /// Get captured frames (for analysis)
  List<Uint8List> get capturedFrames => List.unmodifiable(_capturedFrames);
  
  /// Clear captured frames
  void clearCapturedFrames() {
    _capturedFrames.clear();
  }
  
  /// Start video recording with frame capture
  /// Captures frames at intervals during recording for multi-frame analysis
  /// Returns the video file path
  Future<String> startRecording({
    Duration maxDuration = const Duration(seconds: 4),
    VoidCallback? onRecordingComplete,
  }) async {
    if (_controller == null || !_controller!.value.isInitialized) {
      throw AstraCameraException(message: 'Camera not initialized');
    }

    if (_isRecording) {
      debugPrint('⚠️ Already recording');
      return _currentVideoPath ?? '';
    }

    try {
      debugPrint('🎬 Starting video recording with frame capture...');
      
      // Clear previous frames
      _capturedFrames.clear();
      
      // Store callback
      _onRecordingCompleteCallback = onRecordingComplete;
      
      // Generate unique file path
      final tempDir = await getTemporaryDirectory();
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      _currentVideoPath = '${tempDir.path}/astra_scene_$timestamp.mp4';
      
      // Start recording
      await _controller!.startVideoRecording();
      _isRecording = true;
      _recordingStartTime = DateTime.now();
      
      debugPrint('🎬 Recording started: $_currentVideoPath');
      
      // Calculate frame capture interval
      // For 4 seconds recording with 2 frames: capture at 1s and 3s
        // This gives good coverage of start and end of recording
        final captureTimesMs = [1000, 3000]; // Capture at 1s and 3s
      int frameIndex = 0;
      
      // Start timer for first frame capture
      _frameCaptureTimer?.cancel();
      
      void scheduleNextCapture() {
        if (frameIndex >= captureTimesMs.length || !_isRecording) {
          return;
        }
        
        final delay = frameIndex == 0 
            ? captureTimesMs[0] 
            : captureTimesMs[frameIndex] - captureTimesMs[frameIndex - 1];
        
        _frameCaptureTimer = Timer(Duration(milliseconds: delay), () async {
          if (!_isRecording || frameIndex >= _framesToCapture) {
            return;
          }
          
          try {
            frameIndex++;
            debugPrint('📸 Capturing frame $frameIndex/$_framesToCapture at ${captureTimesMs[frameIndex - 1]}ms...');
            
            // Capture a frame (without stopping recording)
            final frame = await _captureFrameDuringRecording();
            if (frame != null) {
              _capturedFrames.add(frame);
              debugPrint('✅ Frame $frameIndex captured: ${frame.length} bytes');
            }
          } catch (e) {
            debugPrint('⚠️ Frame capture error: $e');
          }
          
          // Schedule next capture
          scheduleNextCapture();
        });
      }
      
      scheduleNextCapture();

      // Auto-stop after max duration - just call the callback
      // The BLoC will handle stopping
      _recordingTimer?.cancel();
      _recordingTimer = Timer(maxDuration, () {
        debugPrint('⏱️ Recording duration reached ${maxDuration.inSeconds}s - triggering callback');
        _frameCaptureTimer?.cancel();
        _onRecordingCompleteCallback?.call();
      });

      return _currentVideoPath!;
    } catch (e) {
      _isRecording = false;
      debugPrint('❌ Recording start failed: $e');
      throw AstraCameraException(message: 'Failed to start recording: $e');
    }
  }
  
  /// Capture a frame during video recording
  /// Note: Some devices may not support this, fallback to null
  Future<Uint8List?> _captureFrameDuringRecording() async {
    if (_controller == null || !_controller!.value.isInitialized) {
      return null;
    }
    
    try {
      // Use takePicture if device supports it during recording
      // Some devices don't support this, in which case we'll get an error
      final XFile file = await _controller!.takePicture();
      final bytes = await file.readAsBytes();
      
      // Process image in isolate for performance
      final processed = await compute(
        _processImageIsolate,
        _ImageProcessParams(
          bytes: bytes,
          targetWidth: 512,
          quality: 85,
        ),
      );
      
      // Clean up temp file
      try {
        await File(file.path).delete();
      } catch (_) {}
      
      return processed;
    } catch (e) {
      debugPrint('⚠️ Cannot capture during recording: $e');
      return null;
    }
  }

  /// Stop video recording and return the file path
  Future<String?> stopRecording() async {
    debugPrint('📹 stopRecording called, isRecording: $_isRecording');
    
    // Clear callback and timer
    _onRecordingCompleteCallback = null;
    _recordingTimer?.cancel();
    _recordingTimer = null;
    
    if (!_isRecording || _controller == null) {
      debugPrint('⚠️ Not recording or controller null');
      return _currentVideoPath; // Return existing path if available
    }

    try {
      debugPrint('🛑 Stopping video recording...');
      
      final videoFile = await _controller!.stopVideoRecording();
      _isRecording = false;
      
      final duration = recordingDurationSeconds;
      _recordingStartTime = null;
      
      // Move to our path
      final targetPath = _currentVideoPath;
      if (targetPath != null) {
        try {
          await File(videoFile.path).copy(targetPath);
          await File(videoFile.path).delete();
          
          final fileSize = await File(targetPath).length();
          debugPrint('✅ Recording stopped: $targetPath ($duration sec, ${fileSize ~/ 1024} KB)');
        } catch (e) {
          debugPrint('⚠️ File copy error: $e, using original path');
          _currentVideoPath = videoFile.path;
          return videoFile.path;
        }
      } else {
        _currentVideoPath = videoFile.path;
        return videoFile.path;
      }
      
      return targetPath;
    } catch (e) {
      _isRecording = false;
      _recordingStartTime = null;
      debugPrint('❌ Recording stop failed: $e');
      // Don't throw - return null and let caller handle
      return null;
    }
  }

  /// Capture a single frame from video for analysis
  /// This extracts a high-quality frame at a specific moment
  Future<Uint8List> captureFrameFromVideo(String videoPath, {int frameIndex = 5}) async {
    // For now, fall back to regular image capture
    // Video frame extraction requires ffmpeg or similar
    return await captureImage();
  }

  /// Clean up video file after analysis
  Future<void> cleanupVideo(String? videoPath) async {
    if (videoPath == null) return;
    try {
      final file = File(videoPath);
      if (await file.exists()) {
        await file.delete();
        debugPrint('🗑️ Video cleaned up: $videoPath');
      }
    } catch (e) {
      debugPrint('⚠️ Video cleanup failed: $e');
    }
  }
  
  /// Stop camera - releases resources but controller can be re-initialized
  Future<void> stopCamera() async {
    debugPrint('📷 Stopping camera...');
    
    // Stop any ongoing recording
    if (_isRecording) {
      try {
        await stopRecording();
      } catch (_) {}
    }
    
    // Stop frame capture
    await stopFrameCapture();
    
    // Dispose controller
    if (_controller != null) {
      try {
        await _controller!.dispose();
        debugPrint('✅ Camera stopped');
      } catch (e) {
        debugPrint('⚠️ Camera stop error: $e');
      }
      _controller = null;
    }
  }
}
