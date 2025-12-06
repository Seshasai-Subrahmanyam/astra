import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter/foundation.dart';

import '../../core/errors/exceptions.dart';
import '../../core/errors/failures.dart';
import '../../domain/repositories/camera_repository.dart';
import '../services/camera_service.dart';

/// Implementation of CameraRepository
/// Follows Dependency Inversion Principle (DIP)
class CameraRepositoryImpl implements CameraRepository {
  final CameraService _cameraService;

  CameraRepositoryImpl(this._cameraService);

  @override
  Future<Either<Failure, CameraController>> initializeCamera() async {
    try {
      final controller = await _cameraService.initializeCamera();
      return Right(controller);
    } on AstraCameraException catch (e) {
      return Left(CameraFailure(message: e.message));
    } catch (e) {
      return Left(CameraFailure(message: 'Unknown error: $e'));
    }
  }

  @override
  Future<Either<Failure, Uint8List>> captureImage() async {
    try {
      final imageBytes = await _cameraService.captureImage();
      return Right(imageBytes);
    } on AstraCameraException catch (e) {
      return Left(CameraFailure(message: e.message));
    } catch (e) {
      return Left(CameraFailure(message: 'Unknown error: $e'));
    }
  }

  @override
  Stream<Uint8List>? get frameStream => _cameraService.frameStream;

  @override
  Future<Either<Failure, void>> startFrameCapture() async {
    try {
      await _cameraService.startFrameCapture();
      return const Right(null);
    } on AstraCameraException catch (e) {
      return Left(CameraFailure(message: e.message));
    } catch (e) {
      return Left(CameraFailure(message: 'Unknown error: $e'));
    }
  }

  @override
  Future<void> stopFrameCapture() async {
    await _cameraService.stopFrameCapture();
  }

  @override
  Future<void> dispose() async {
    await _cameraService.dispose();
  }
  
  @override
  Future<void> stopCamera() async {
    await _cameraService.stopCamera();
  }

  @override
  bool get isInitialized => _cameraService.isInitialized;

  @override
  CameraController? get controller => _cameraService.controller;
  
  @override
  void markSceneComplete() {
    _cameraService.markSceneComplete();
  }
  
  // ============================================
  // VIDEO RECORDING METHODS (NEW)
  // ============================================
  
  @override
  bool get isRecording => _cameraService.isRecording;
  
  @override
  Future<String> startRecording({
    Duration maxDuration = const Duration(seconds: 10),
    VoidCallback? onRecordingComplete,
  }) async {
    return await _cameraService.startRecording(
      maxDuration: maxDuration,
      onRecordingComplete: onRecordingComplete,
    );
  }
  
  @override
  Future<String?> stopRecording() async {
    return await _cameraService.stopRecording();
  }
  
  @override
  Future<void> cleanupVideo(String? videoPath) async {
    await _cameraService.cleanupVideo(videoPath);
  }
  
  // ============================================
  // MULTI-FRAME CAPTURE
  // ============================================
  
  @override
  List<Uint8List> get capturedFrames => _cameraService.capturedFrames;
  
  @override
  void clearCapturedFrames() {
    _cameraService.clearCapturedFrames();
  }
}
