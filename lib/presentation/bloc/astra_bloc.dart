import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/constants/app_constants.dart';
import '../../core/utils/danger_detector.dart';
import '../../data/services/tool_executor_service.dart';
import '../../di/injection.dart';
import '../../domain/entities/app_state.dart';
import '../../domain/repositories/camera_repository.dart';
import '../../domain/repositories/feedback_repository.dart';
import '../../domain/repositories/vision_repository.dart';
import '../../domain/usecases/analyze_scene_usecase.dart';
import '../../domain/usecases/provide_feedback_usecase.dart';
import 'astra_event.dart';
import 'astra_state.dart';

/// Main BLoC for the Astra accessibility app
/// NEW: Volume button triggered video recording for scene analysis
/// Uses Cactus SDK for vision analysis with danger detection and feedback
class AstraBloc extends Bloc<AstraEvent, AstraState> {
  final VisionRepository _visionRepository;
  final CameraRepository _cameraRepository;
  final FeedbackRepository _feedbackRepository;
  final AnalyzeSceneUseCase _analyzeSceneUseCase;

  // ignore: unused_field - kept for legacy mode if needed
  final ProvideFeedbackUseCase _provideFeedbackUseCase;

  StreamSubscription? _frameSubscription;
  bool _isProcessing = false;
  
  /// Recording timer for progress updates
  Timer? _recordingTimer;
  int _recordingSeconds = 0;
  
  /// Recording duration from config
  int get _maxRecordingSeconds => VisionConfig.recordingDurationSeconds;

  AstraBloc({
    required VisionRepository visionRepository,
    required CameraRepository cameraRepository,
    required FeedbackRepository feedbackRepository,
    required AnalyzeSceneUseCase analyzeSceneUseCase,
    required ProvideFeedbackUseCase provideFeedbackUseCase,
  }) : _visionRepository = visionRepository,
       _cameraRepository = cameraRepository,
       _feedbackRepository = feedbackRepository,
       _analyzeSceneUseCase = analyzeSceneUseCase,
       _provideFeedbackUseCase = provideFeedbackUseCase,
       super(AstraState.initial()) {
    on<InitializeApp>(_onInitializeApp);
    on<DownloadModel>(_onDownloadModel);
    on<DownloadProgressUpdated>(_onDownloadProgressUpdated);
    on<InitializeModel>(_onInitializeModel);
    on<InitializeCamera>(_onInitializeCamera);
    on<StartAnalysis>(_onStartAnalysis);
    on<StopAnalysis>(_onStopAnalysis);
    on<AnalysisStarted>(_onAnalysisStarted);
    on<AnalysisCompleted>(_onAnalysisCompleted);
    on<AnalysisFailed>(_onAnalysisFailed);
    on<StreamingChunkReceived>(_onStreamingChunkReceived);
    on<UpdateSettings>(_onUpdateSettings);
    on<ToggleVoiceFeedback>(_onToggleVoiceFeedback);
    on<ToggleHapticFeedback>(_onToggleHapticFeedback);
    on<ToggleDangerAlerts>(_onToggleDangerAlerts);
    on<StopSpeech>(_onStopSpeech);
    on<ResetApp>(_onResetApp);
    
    // NEW: Recording events
    on<StartRecording>(_onStartRecording);
    on<StopRecording>(_onStopRecording);
    on<RecordingProgressUpdated>(_onRecordingProgressUpdated);
    on<RecordingComplete>(_onRecordingComplete);
    on<VolumeButtonLongPressStarted>(_onVolumeButtonLongPressStarted);
    on<VolumeButtonReleased>(_onVolumeButtonReleased);
    
    // Morse overlay events
    on<ShowMorseOverlay>(_onShowMorseOverlay);
    on<HideMorseOverlay>(_onHideMorseOverlay);
  }

  Future<void> _onInitializeApp(
    InitializeApp event,
    Emitter<AstraState> emit,
  ) async {
    emit(state.copyWith(status: AppStatus.loading, clearError: true));

    // Initialize TTS
    final ttsResult = await _feedbackRepository.initializeTTS();
    if (ttsResult.isLeft()) {
      emit(
        state.copyWith(
          status: AppStatus.error,
          errorMessage: 'Failed to initialize text-to-speech',
        ),
      );
      return;
    }

    // Update tool executor with initial settings
    _updateToolExecutorSettings(state.settings);

    // Check if model is already downloaded
    final isDownloaded = await _visionRepository.isModelDownloaded();

    if (isDownloaded) {
      add(const InitializeModel());
    } else {
      add(const DownloadModel());
    }
  }

  Future<void> _onDownloadModel(
    DownloadModel event,
    Emitter<AstraState> emit,
  ) async {
    emit(
      state.copyWith(
        status: AppStatus.modelDownloading,
        downloadProgress: ModelDownloadProgress.initial(),
      ),
    );

    final result = await _visionRepository.downloadModel(
      onProgress: (progress) {
        // Use add() to dispatch progress update events
        add(DownloadProgressUpdated(progress));
      },
    );

    result.fold(
      (failure) => emit(
        state.copyWith(status: AppStatus.error, errorMessage: failure.message),
      ),
      (_) => add(const InitializeModel()),
    );
  }

  /// Handle download progress updates
  void _onDownloadProgressUpdated(
    DownloadProgressUpdated event,
    Emitter<AstraState> emit,
  ) {
    // Only update if still downloading
    if (state.status != AppStatus.modelDownloading) return;

    emit(state.copyWith(downloadProgress: event.progress));
    debugPrint(
      'Download: ${(event.progress.progress * 100).toStringAsFixed(1)}% - ${event.progress.status}',
    );
  }

  Future<void> _onInitializeModel(
    InitializeModel event,
    Emitter<AstraState> emit,
  ) async {
    emit(
      state.copyWith(
        status: AppStatus.modelInitializing,
        clearDownloadProgress: true,
      ),
    );

    final result = await _visionRepository.initializeModel();

    result.fold(
      (failure) => emit(
        state.copyWith(status: AppStatus.error, errorMessage: failure.message),
      ),
      (_) {
        // Don't initialize camera yet - only when recording starts
        // Mark app as ready, camera will be initialized on demand
        debugPrint('✅ Model ready - camera will start on recording');
        emit(state.copyWith(status: AppStatus.ready));
      },
    );
  }

  Future<void> _onInitializeCamera(
    InitializeCamera event,
    Emitter<AstraState> emit,
  ) async {
    debugPrint('📷 Initializing camera on demand...');
    final result = await _cameraRepository.initializeCamera();

    result.fold(
      (failure) {
        debugPrint('❌ Camera init failed: ${failure.message}');
        emit(
          state.copyWith(status: AppStatus.error, errorMessage: failure.message),
        );
      },
      (controller) {
        debugPrint('✅ Camera initialized successfully');
        emit(
          state.copyWith(cameraController: controller),
        );
      },
    );
  }

  /// Buffer to accumulate streaming text
  final StringBuffer _streamingBuffer = StringBuffer();

  Future<void> _onStartAnalysis(
    StartAnalysis event,
    Emitter<AstraState> emit,
  ) async {
    if (!state.isReadyForAnalysis || state.isAnalyzing) return;

    emit(state.copyWith(
      status: AppStatus.analyzing,
      isAnalyzing: true,
      clearStreamingText: true,
    ));

    // Ensure tool executor has latest settings
    _updateToolExecutorSettings(state.settings);

    // Start frame capture
    await _cameraRepository.startFrameCapture();

    // Subscribe to frame stream for continuous analysis
    _frameSubscription = _cameraRepository.frameStream?.listen(
      (imageBytes) async {
        // Skip if still processing previous frame (double check)
        if (_isProcessing) {
          debugPrint('⏭️ Skipping frame - still processing');
          return;
        }
        _isProcessing = true;

        try {
          // Show processing state
          add(const AnalysisStarted());

          // Clear streaming buffer for new scene
          _streamingBuffer.clear();

          debugPrint('🔍 Starting new scene analysis...');

          // Analyze with streaming callback for real-time feedback
          final analysisResult = await _analyzeSceneUseCase(
            imageBytes,
            onStreamChunk: (chunk, isComplete) {
              // Update buffer with streamed text
              if (!isComplete) {
                _streamingBuffer.clear();
                _streamingBuffer.write(chunk);
              }
              add(StreamingChunkReceived(
                chunk: chunk,
                partialText: _streamingBuffer.toString(),
                isComplete: isComplete,
              ));
            },
          );

          analysisResult.fold(
            (failure) {
              // Skip certain errors silently
              final msg = failure.message;
              if (!msg.contains('Throttled') && !msg.contains('in progress')) {
                add(AnalysisFailed(msg));
              }
              // Mark scene complete to allow next frame
              _cameraRepository.markSceneComplete();
            },
            (analysis) {
              add(AnalysisCompleted(analysis));
              // Scene complete - ready for next frame
              _cameraRepository.markSceneComplete();
            },
          );
        } catch (e) {
          final errorMsg = e.toString();
          // Skip certain errors - normal during continuous analysis
          if (!errorMsg.contains('Throttled') && !errorMsg.contains('in progress')) {
            debugPrint('❌ Analysis error: $errorMsg');
            add(AnalysisFailed(errorMsg));
          }
          // Mark scene complete even on error
          _cameraRepository.markSceneComplete();
        } finally {
          _isProcessing = false;
        }
      },
      onError: (error) {
        debugPrint('Stream error: $error');
        _cameraRepository.markSceneComplete();
      },
    );
  }

  /// Handle analysis started - show loading state
  void _onAnalysisStarted(AnalysisStarted event, Emitter<AstraState> emit) {
    if (!state.isAnalyzing) return;

    emit(state.copyWith(
      isProcessingFrame: true,
      isStreaming: true,
      clearStreamingText: true,
    ));
  }

  /// Handle streaming chunks - update UI in real-time
  void _onStreamingChunkReceived(
    StreamingChunkReceived event,
    Emitter<AstraState> emit,
  ) {
    if (!state.isAnalyzing) return;

    emit(state.copyWith(
      isStreaming: !event.isComplete,
      streamingText: event.partialText,
      isProcessingFrame: !event.isComplete,
    ));
  }

  /// Handle analysis completed event
  void _onAnalysisCompleted(AnalysisCompleted event, Emitter<AstraState> emit) {
    // Only update if still analyzing
    if (!state.isAnalyzing) return;

    debugPrint('✅ Analysis complete: ${event.analysis.description}');

    emit(state.copyWith(
      currentAnalysis: event.analysis,
      analysisCount: state.analysisCount + 1,
      isStreaming: false,
      isProcessingFrame: false,
      // Keep the final description visible (don't clear streaming text)
      streamingText: event.analysis.description,
    ));
  }

  /// Handle analysis failed event
  void _onAnalysisFailed(AnalysisFailed event, Emitter<AstraState> emit) {
    // Log error but continue analyzing
    debugPrint('Analysis failed: ${event.errorMessage}');
    
    emit(state.copyWith(
      isStreaming: false,
      isProcessingFrame: false,
    ));
  }

  Future<void> _onStopAnalysis(
    StopAnalysis event,
    Emitter<AstraState> emit,
  ) async {
    _frameSubscription?.cancel();
    _frameSubscription = null;
    _isProcessing = false;
    _streamingBuffer.clear();

    await _cameraRepository.stopFrameCapture();
    await _feedbackRepository.stopSpeaking();
    await _feedbackRepository.cancelVibration();

    emit(state.copyWith(
      status: AppStatus.ready,
      isAnalyzing: false,
      isStreaming: false,
      isProcessingFrame: false,
      clearAnalysis: true,
      clearStreamingText: true,
    ));
  }

  /// Update tool executor service with current settings
  void _updateToolExecutorSettings(AccessibilitySettings settings) {
    try {
      final toolExecutor = sl<ToolExecutorService>();
      toolExecutor.updateSettings(settings);
    } catch (e) {
      // Service not registered yet, will be updated later
    }
  }

  void _onUpdateSettings(UpdateSettings event, Emitter<AstraState> emit) {
    emit(state.copyWith(settings: event.settings));

    // Update tool executor with new settings
    _updateToolExecutorSettings(event.settings);

    // Apply speech settings
    _feedbackRepository.setSpeechRate(event.settings.speechRate);
    _feedbackRepository.setSpeechPitch(event.settings.speechPitch);
  }

  void _onToggleVoiceFeedback(
    ToggleVoiceFeedback event,
    Emitter<AstraState> emit,
  ) {
    final newSettings = state.settings.copyWith(
      enableVoiceFeedback: !state.settings.enableVoiceFeedback,
    );
    emit(state.copyWith(settings: newSettings));
    _updateToolExecutorSettings(newSettings);
  }

  void _onToggleHapticFeedback(
    ToggleHapticFeedback event,
    Emitter<AstraState> emit,
  ) {
    final newSettings = state.settings.copyWith(
      enableHapticFeedback: !state.settings.enableHapticFeedback,
    );
    emit(state.copyWith(settings: newSettings));
    _updateToolExecutorSettings(newSettings);
  }

  void _onToggleDangerAlerts(
    ToggleDangerAlerts event,
    Emitter<AstraState> emit,
  ) {
    final newSettings = state.settings.copyWith(
      enableDangerAlerts: !state.settings.enableDangerAlerts,
    );
    emit(state.copyWith(settings: newSettings));
    _updateToolExecutorSettings(newSettings);
  }

  Future<void> _onStopSpeech(StopSpeech event, Emitter<AstraState> emit) async {
    await _feedbackRepository.stopSpeaking();
  }

  Future<void> _onResetApp(ResetApp event, Emitter<AstraState> emit) async {
    add(const StopAnalysis());
    await _visionRepository.unloadModel();
    await _cameraRepository.dispose();

    emit(AstraState.initial());
  }

  // ============================================
  // RECORDING EVENT HANDLERS (NEW)
  // Volume button triggered video analysis
  // ============================================

  /// Volume button long press detected - start recording
  Future<void> _onVolumeButtonLongPressStarted(
    VolumeButtonLongPressStarted event,
    Emitter<AstraState> emit,
  ) async {
    debugPrint('🔊 Volume button long press detected!');
    
    // Provide haptic feedback to confirm
    await _feedbackRepository.vibrateDangerAlert(DangerLevel.caution);
    
    // Speak confirmation
    if (state.settings.enableVoiceFeedback) {
      await _feedbackRepository.speak('Recording starting');
    }
    
    // Start recording
    add(const StartRecording());
  }

  /// Volume button released
  Future<void> _onVolumeButtonReleased(
    VolumeButtonReleased event,
    Emitter<AstraState> emit,
  ) async {
    // Recording continues until complete or manually stopped
    debugPrint('🔊 Volume button released');
  }

  /// Start video recording
  Future<void> _onStartRecording(
    StartRecording event,
    Emitter<AstraState> emit,
  ) async {
    if (state.recordingState != RecordingState.idle) {
      debugPrint('⚠️ Already recording or processing');
      return;
    }

    try {
      debugPrint('🎬 Starting recording...');
      
      // Show preparing state
      emit(state.copyWith(
        recordingState: RecordingState.preparing,
        showCameraPreview: true,
        clearStreamingText: true,
        clearAnalysis: true,
      ));
      
      // Initialize camera if not ready
      if (!state.isCameraReady) {
        debugPrint('📷 Camera not ready, initializing...');
        final cameraResult = await _cameraRepository.initializeCamera();
        
        final controller = cameraResult.fold(
          (failure) {
            debugPrint('❌ Camera init failed: ${failure.message}');
            return null;
          },
          (ctrl) {
            debugPrint('✅ Camera initialized');
            return ctrl;
          },
        );
        
        if (controller == null) {
          emit(state.copyWith(
            recordingState: RecordingState.idle,
            showCameraPreview: false,
            errorMessage: 'Failed to initialize camera',
          ));
          return;
        }
        
        emit(state.copyWith(cameraController: controller));
        
        // Small delay for camera to stabilize
        await Future.delayed(const Duration(milliseconds: 500));
      }
      
      // Update state to recording
      emit(state.copyWith(
        recordingState: RecordingState.recording,
        showCameraPreview: true,
        recordingSecondsElapsed: 0,
        recordingTotalSeconds: _maxRecordingSeconds,
      ));

      // Start video recording
      await _cameraRepository.startRecording(
        maxDuration: Duration(seconds: _maxRecordingSeconds),
        onRecordingComplete: () {
          add(const StopRecording());
        },
      );

      // Start progress timer
      _recordingSeconds = 0;
      _recordingTimer?.cancel();
      _recordingTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        _recordingSeconds++;
        add(RecordingProgressUpdated(
          secondsElapsed: _recordingSeconds,
          totalSeconds: _maxRecordingSeconds,
        ));
        
        if (_recordingSeconds >= _maxRecordingSeconds) {
          timer.cancel();
        }
      });

    } catch (e) {
      debugPrint('❌ Recording start failed: $e');
      emit(state.copyWith(
        recordingState: RecordingState.idle,
        showCameraPreview: false,
        errorMessage: 'Failed to start recording: $e',
      ));
    }
  }

  /// Recording progress update
  void _onRecordingProgressUpdated(
    RecordingProgressUpdated event,
    Emitter<AstraState> emit,
  ) {
    if (state.recordingState != RecordingState.recording) return;
    
    emit(state.copyWith(
      recordingSecondsElapsed: event.secondsElapsed,
      recordingTotalSeconds: event.totalSeconds,
    ));
  }

  /// Stop video recording and start analysis
  Future<void> _onStopRecording(
    StopRecording event,
    Emitter<AstraState> emit,
  ) async {
    debugPrint('📹 StopRecording event received');
    debugPrint('📹 Current recording state: ${state.recordingState}');
    
    if (state.recordingState != RecordingState.recording) {
      debugPrint('⚠️ Not in recording state, ignoring');
      return;
    }

    try {
      debugPrint('🛑 Stopping recording...');
      
      _recordingTimer?.cancel();
      _recordingTimer = null;

      // Transition to processing state and hide camera preview
      // Camera will be disposed soon, so hide preview to avoid using disposed controller
      emit(state.copyWith(
        recordingState: RecordingState.processing,
        showCameraPreview: false,  // Hide preview before disposing camera
      ));

      // Stop recording and get video path
      final videoPath = await _cameraRepository.stopRecording();
      debugPrint('📹 Video path from stopRecording: $videoPath');
      
      // Use a dummy path if null (we'll capture fresh image anyway)
      final pathToUse = videoPath ?? 'recording_complete';
      
      // HAPTIC FEEDBACK: Recording complete
      if (state.settings.enableHapticFeedback) {
        debugPrint('📳 Playing haptic feedback');
        await _feedbackRepository.vibrateDangerAlert(DangerLevel.caution);
        
        // Show morse overlay for "recording done"
        emit(state.copyWith(
          showMorseOverlay: true,
          currentMorsePattern: '.-.',  // 'R' for Recording done
          currentMorseLabel: 'RECORDING DONE',
        ));
      }
      
      // TTS FEEDBACK: Recording done, analyzing
      if (state.settings.enableVoiceFeedback) {
        debugPrint('🔊 Playing TTS feedback');
        await _feedbackRepository.speak('Recording complete. Analyzing scene now.');
      }
      
      // Hide morse overlay after 2 seconds
      await Future.delayed(const Duration(seconds: 2));
      emit(state.copyWith(showMorseOverlay: false));
      
      debugPrint('🚀 Dispatching RecordingComplete event');
      // Start analysis
      add(RecordingComplete(pathToUse));
      
    } catch (e, stackTrace) {
      debugPrint('❌ Stop recording failed: $e');
      debugPrint('📍 Stack trace: $stackTrace');
      emit(state.copyWith(
        recordingState: RecordingState.idle,
        showCameraPreview: false,
        errorMessage: 'Recording failed: $e',
      ));
    }
  }

  /// Recording complete - analyze the captured frames
  /// Uses multiple frames for better accuracy and motion detection
  Future<void> _onRecordingComplete(
    RecordingComplete event,
    Emitter<AstraState> emit,
  ) async {
    try {
      debugPrint('🔍 RecordingComplete event received');
      debugPrint('📹 Video path: ${event.videoPath}');
      
      // Get frames captured during recording
      final capturedFrames = _cameraRepository.capturedFrames;
      debugPrint('📸 Captured frames during recording: ${capturedFrames.length}');
      
      // Stop camera - we don't need it anymore
      debugPrint('📷 Stopping camera...');
      await _cameraRepository.stopCamera();
      
      // Clear camera controller from state
      emit(state.copyWith(clearCameraController: true));
      
      // Check if we have any frames
      List<Uint8List> framesToAnalyze = [];
      
      if (capturedFrames.isNotEmpty) {
        // Use captured frames (multi-frame analysis)
        framesToAnalyze = List.from(capturedFrames);
        debugPrint('✅ Using ${framesToAnalyze.length} captured frames for multi-frame analysis');
      } else {
        // Fallback: capture a single frame now (if camera still works)
        debugPrint('⚠️ No frames captured during recording, trying single capture...');
        
        // Re-initialize camera briefly for single capture
        final cameraResult = await _cameraRepository.initializeCamera();
        await cameraResult.fold(
          (failure) async {
            debugPrint('❌ Camera re-init failed: ${failure.message}');
          },
          (controller) async {
            emit(state.copyWith(cameraController: controller));
            await Future.delayed(const Duration(milliseconds: 300));
            
            final captureResult = await _cameraRepository.captureImage();
            captureResult.fold(
              (failure) {
                debugPrint('❌ Single capture failed: ${failure.message}');
              },
              (bytes) {
                debugPrint('✅ Single frame captured: ${bytes.length} bytes');
                framesToAnalyze.add(bytes);
              },
            );
            
            await _cameraRepository.stopCamera();
            emit(state.copyWith(clearCameraController: true));
          },
        );
      }
      
      // Clear captured frames from camera service
      _cameraRepository.clearCapturedFrames();
      
      if (framesToAnalyze.isEmpty) {
        debugPrint('⚠️ No frames available for analysis');
        emit(state.copyWith(
          recordingState: RecordingState.idle,
          showCameraPreview: false,
          streamingText: 'No images captured. Please try again and hold steady.',
        ));
        await _cameraRepository.cleanupVideo(event.videoPath);
        return;
      }

      // Update tool executor settings
      _updateToolExecutorSettings(state.settings);

      // Clear streaming buffer
      _streamingBuffer.clear();

      debugPrint('🤖 Starting AI analysis with ${framesToAnalyze.length} frames...');
      
      // Analyze frames (uses multi-frame if multiple, single if one)
      final analysisResult = await _visionRepository.analyzeMultipleImages(
        framesToAnalyze,
        onStreamChunk: (chunk, isComplete) {
          if (!isComplete) {
            _streamingBuffer.clear();
            _streamingBuffer.write(chunk);
          }
          add(StreamingChunkReceived(
            chunk: chunk,
            partialText: _streamingBuffer.toString(),
            isComplete: isComplete,
          ));
        },
      );

      await analysisResult.fold(
        (failure) async {
          debugPrint('❌ Analysis failed: ${failure.message}');
          emit(state.copyWith(
            recordingState: RecordingState.idle,
            showCameraPreview: false,
            streamingText: 'Analysis failed: ${failure.message}',
          ));
        },
        (analysis) async {
          debugPrint('✅ Analysis complete: ${analysis.description}');
          
          // Update state with analysis - RESET recording state
          emit(state.copyWith(
            currentAnalysis: analysis,
            analysisCount: state.analysisCount + 1,
            recordingState: RecordingState.idle,
            showCameraPreview: false,
            isStreaming: false,
            streamingText: analysis.description,
          ));
          
          debugPrint('📊 State after analysis: recordingState=${RecordingState.idle}');
          
          // Show morse overlay with haptic feedback
          await _showMorseForDangerInfo(analysis.dangerInfo, emit);
        },
      );

      // Cleanup video file
      await _cameraRepository.cleanupVideo(event.videoPath);
      
      debugPrint('✅ Recording flow complete - state reset to idle');

    } catch (e, stackTrace) {
      debugPrint('❌ Analysis error: $e');
      debugPrint('📍 Stack trace: $stackTrace');
      
      // Stop camera on error too
      await _cameraRepository.stopCamera();
      
      emit(state.copyWith(
        recordingState: RecordingState.idle,
        showCameraPreview: false,
        clearCameraController: true,
        errorMessage: 'Analysis failed: $e',
      ));
    }
  }

  // ============================================
  // MORSE OVERLAY EVENT HANDLERS
  // ============================================
  
  /// Show morse code overlay
  void _onShowMorseOverlay(
    ShowMorseOverlay event,
    Emitter<AstraState> emit,
  ) {
    emit(state.copyWith(
      showMorseOverlay: true,
      currentMorsePattern: event.morsePattern,
      currentMorseLabel: event.label,
    ));
  }
  
  /// Hide morse code overlay
  void _onHideMorseOverlay(
    HideMorseOverlay event,
    Emitter<AstraState> emit,
  ) {
    emit(state.copyWith(
      showMorseOverlay: false,
      currentMorsePattern: '',
      currentMorseLabel: '',
    ));
  }
  
  /// Helper: Show morse overlay for danger info
  Future<void> _showMorseForDangerInfo(
    DangerInfo dangerInfo,
    Emitter<AstraState> emit,
  ) async {
    if (!state.settings.enableHapticFeedback) return;
    
    String pattern;
    String label;
    
    switch (dangerInfo.type) {
      case DangerType.vehicle:
        pattern = MorseCode.vehicle;
        label = 'VEHICLE';
        break;
      case DangerType.water:
        pattern = MorseCode.water;
        label = 'WATER';
        break;
      case DangerType.road:
        pattern = MorseCode.road;
        label = 'ROAD';
        break;
      case DangerType.obstacle:
        pattern = MorseCode.obstacle;
        label = 'OBSTACLE';
        break;
      case DangerType.general:
        if (dangerInfo.level == DangerLevel.safe) {
          pattern = MorseCode.safe;
          label = 'SAFE';
        } else {
          pattern = MorseCode.danger;
          label = 'DANGER';
        }
        break;
      case DangerType.none:
        pattern = MorseCode.safe;
        label = 'SAFE';
        break;
    }
    
    emit(state.copyWith(
      showMorseOverlay: true,
      currentMorsePattern: pattern,
      currentMorseLabel: label,
    ));
    
    // Play haptic
    await _feedbackRepository.vibrateDangerAlert(dangerInfo.level);
    
    // Auto hide after 3 seconds
    await Future.delayed(const Duration(seconds: 3));
    add(const HideMorseOverlay());
  }

  @override
  Future<void> close() async {
    _frameSubscription?.cancel();
    _recordingTimer?.cancel();
    _isProcessing = false;
    await _cameraRepository.dispose();
    await _visionRepository.unloadModel();
    return super.close();
  }
}
