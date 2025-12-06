import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:dartz/dartz.dart';

import '../../core/errors/failures.dart';

import 'package:flutter/foundation.dart';

/// Repository interface for camera operations
/// Follows Interface Segregation Principle (ISP)
abstract class CameraRepository {
  /// Initialize the camera
  Future<Either<Failure, CameraController>> initializeCamera();

  /// Capture a single image
  Future<Either<Failure, Uint8List>> captureImage();

  /// Get a stream of camera frames
  Stream<Uint8List>? get frameStream;

  /// Start capturing frames
  Future<Either<Failure, void>> startFrameCapture();

  /// Stop capturing frames
  Future<void> stopFrameCapture();

  /// Dispose camera resources
  Future<void> dispose();
  
  /// Stop camera (release resources but don't fully dispose)
  Future<void> stopCamera();

  /// Check if camera is initialized
  bool get isInitialized;

  /// Get the camera controller
  CameraController? get controller;
  
  /// Mark current scene analysis as complete
  /// Signals camera to allow next frame capture
  void markSceneComplete();
  
  // ============================================
  // VIDEO RECORDING METHODS (NEW)
  // ============================================
  
  /// Check if currently recording video
  bool get isRecording;
  
  /// Start video recording
  /// [maxDuration] - Auto-stop after this duration
  /// [onRecordingComplete] - Called when recording auto-stops
  Future<String> startRecording({
    Duration maxDuration,
    VoidCallback? onRecordingComplete,
  });
  
  /// Stop video recording and return the video file path
  Future<String?> stopRecording();
  
  /// Clean up video file after analysis
  Future<void> cleanupVideo(String? videoPath);
  
  // ============================================
  // MULTI-FRAME CAPTURE (NEW)
  // For better scene analysis accuracy
  // ============================================
  
  /// Get frames captured during recording
  /// Returns list of image bytes captured at intervals
  List<Uint8List> get capturedFrames;
  
  /// Clear captured frames after analysis
  void clearCapturedFrames();
}
