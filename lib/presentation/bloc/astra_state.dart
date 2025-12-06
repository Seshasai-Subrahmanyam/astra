import 'package:camera/camera.dart';
import 'package:equatable/equatable.dart';

import '../../domain/entities/app_state.dart';
import '../../domain/entities/scene_analysis.dart';

/// Recording state for volume button triggered analysis
enum RecordingState {
  idle,           // Not recording
  preparing,      // Volume button held, preparing to record
  recording,      // Actively recording video
  processing,     // Processing recorded video
}

/// State class for Astra BLoC
class AstraState extends Equatable {
  final AppStatus status;
  final CameraController? cameraController;
  final SceneAnalysis? currentAnalysis;
  final String? errorMessage;
  final ModelDownloadProgress? downloadProgress;
  final AccessibilitySettings settings;
  final bool isAnalyzing;
  final int analysisCount;
  
  /// Streaming-related state
  final bool isStreaming;
  final String streamingText;
  final bool isProcessingFrame;
  
  /// Recording-related state (NEW)
  final RecordingState recordingState;
  final int recordingSecondsElapsed;
  final int recordingTotalSeconds;
  final bool showCameraPreview;  // Only show when recording
  
  /// Morse code overlay state
  final bool showMorseOverlay;
  final String currentMorsePattern;
  final String currentMorseLabel;

  const AstraState({
    this.status = AppStatus.initial,
    this.cameraController,
    this.currentAnalysis,
    this.errorMessage,
    this.downloadProgress,
    this.settings = const AccessibilitySettings(),
    this.isAnalyzing = false,
    this.analysisCount = 0,
    this.isStreaming = false,
    this.streamingText = '',
    this.isProcessingFrame = false,
    this.recordingState = RecordingState.idle,
    this.recordingSecondsElapsed = 0,
    this.recordingTotalSeconds = 10,
    this.showCameraPreview = false,
    this.showMorseOverlay = false,
    this.currentMorsePattern = '',
    this.currentMorseLabel = '',
  });

  /// Create initial state
  factory AstraState.initial() => const AstraState();

  /// Copy with method for immutability
  AstraState copyWith({
    AppStatus? status,
    CameraController? cameraController,
    SceneAnalysis? currentAnalysis,
    String? errorMessage,
    ModelDownloadProgress? downloadProgress,
    AccessibilitySettings? settings,
    bool? isAnalyzing,
    int? analysisCount,
    bool? isStreaming,
    String? streamingText,
    bool? isProcessingFrame,
    RecordingState? recordingState,
    int? recordingSecondsElapsed,
    int? recordingTotalSeconds,
    bool? showCameraPreview,
    bool? showMorseOverlay,
    String? currentMorsePattern,
    String? currentMorseLabel,
    bool clearError = false,
    bool clearAnalysis = false,
    bool clearDownloadProgress = false,
    bool clearStreamingText = false,
    bool clearCameraController = false,
  }) {
    return AstraState(
      status: status ?? this.status,
      cameraController: clearCameraController 
          ? null 
          : (cameraController ?? this.cameraController),
      currentAnalysis: clearAnalysis
          ? null
          : (currentAnalysis ?? this.currentAnalysis),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      downloadProgress: clearDownloadProgress
          ? null
          : (downloadProgress ?? this.downloadProgress),
      settings: settings ?? this.settings,
      isAnalyzing: isAnalyzing ?? this.isAnalyzing,
      analysisCount: analysisCount ?? this.analysisCount,
      isStreaming: isStreaming ?? this.isStreaming,
      streamingText: clearStreamingText ? '' : (streamingText ?? this.streamingText),
      isProcessingFrame: isProcessingFrame ?? this.isProcessingFrame,
      recordingState: recordingState ?? this.recordingState,
      recordingSecondsElapsed: recordingSecondsElapsed ?? this.recordingSecondsElapsed,
      recordingTotalSeconds: recordingTotalSeconds ?? this.recordingTotalSeconds,
      showCameraPreview: showCameraPreview ?? this.showCameraPreview,
      showMorseOverlay: showMorseOverlay ?? this.showMorseOverlay,
      currentMorsePattern: currentMorsePattern ?? this.currentMorsePattern,
      currentMorseLabel: currentMorseLabel ?? this.currentMorseLabel,
    );
  }

  /// Check if camera is ready
  bool get isCameraReady =>
      cameraController != null && cameraController!.value.isInitialized;

  /// Check if the app is ready for analysis
  bool get isReadyForAnalysis =>
      status == AppStatus.ready || status == AppStatus.analyzing;

  /// Check if there's an active danger
  bool get hasDanger => currentAnalysis?.isDangerous ?? false;

  /// Check if there's a critical danger
  bool get hasCriticalDanger => currentAnalysis?.isCritical ?? false;

  /// Check if currently recording
  bool get isRecording => recordingState == RecordingState.recording;
  
  /// Get recording progress (0.0 to 1.0)
  double get recordingProgress => recordingTotalSeconds > 0 
      ? recordingSecondsElapsed / recordingTotalSeconds 
      : 0.0;

  @override
  List<Object?> get props => [
    status,
    cameraController?.value.isInitialized,
    currentAnalysis,
    errorMessage,
    downloadProgress,
    settings,
    isAnalyzing,
    analysisCount,
    isStreaming,
    streamingText,
    isProcessingFrame,
    recordingState,
    recordingSecondsElapsed,
    recordingTotalSeconds,
    showCameraPreview,
    showMorseOverlay,
    currentMorsePattern,
    currentMorseLabel,
  ];
}
