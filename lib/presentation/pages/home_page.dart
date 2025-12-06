import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/utils/danger_detector.dart';
import '../../data/services/hardware_button_service.dart';
import '../../di/injection.dart';
import '../../domain/entities/app_state.dart';
import '../bloc/astra_bloc.dart';
import '../bloc/astra_event.dart';
import '../bloc/astra_state.dart';
import '../theme/app_theme.dart';
import '../widgets/camera_preview_widget.dart';
import '../widgets/danger_indicator_widget.dart';
import '../widgets/loading_overlay_widget.dart';
import '../widgets/morse_code_overlay.dart';
import '../widgets/recording_overlay_widget.dart';
import '../widgets/scene_description_widget.dart';
import '../widgets/volume_countdown_overlay.dart';
import 'settings_page.dart';

/// Main home page of the Astra accessibility app
/// Features:
/// - Volume up button long press (3 sec) triggers recording
/// - Visual countdown overlay during button hold
/// - Automatic 6-second video recording
/// - AI scene analysis with haptic/voice feedback
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  // Track button press for simulated volume button
  bool _isButtonPressed = false;
  
  // Track previous recording state to detect changes
  RecordingState? _previousRecordingState;
  
  // Hardware button service for volume key detection
  late final HardwareButtonService _hardwareButtonService;
  
  // Volume button countdown state
  bool _showVolumeCountdown = false;
  int _countdownSeconds = 3;

  @override
  void initState() {
    super.initState();
    _initializeHardwareButtons();
  }
  
  @override
  void dispose() {
    _hardwareButtonService.dispose();
    super.dispose();
  }
  
  /// Initialize hardware volume button listener
  void _initializeHardwareButtons() {
    _hardwareButtonService = getIt<HardwareButtonService>();
    _hardwareButtonService.initialize();
    
    // Set up callbacks
    _hardwareButtonService.onVolumeUpPressed = () {
      debugPrint('🔊 HomePage: Volume UP pressed');
      if (mounted) {
        setState(() {
          _showVolumeCountdown = true;
          _countdownSeconds = 3;
        });
      }
    };
    
    _hardwareButtonService.onCountdownUpdate = (seconds) {
      debugPrint('⏱️ HomePage: Countdown - $seconds seconds');
      if (mounted) {
        setState(() {
          _countdownSeconds = seconds;
        });
      }
    };
    
    _hardwareButtonService.onLongPressStart = () {
      debugPrint('🎬 HomePage: Long press detected - starting recording');
      if (mounted) {
        setState(() {
          _showVolumeCountdown = false;
        });
        // Trigger recording via BLoC
        context.read<AstraBloc>().add(const VolumeButtonLongPressStarted());
      }
    };
    
    _hardwareButtonService.onVolumeUpReleased = () {
      debugPrint('🔊 HomePage: Volume UP released');
      if (mounted && _showVolumeCountdown) {
        // Cancelled before long press
        setState(() {
          _showVolumeCountdown = false;
        });
      }
    };
  }
  
  /// Cancel volume button countdown
  void _cancelVolumeCountdown() {
    _hardwareButtonService.cancelLongPress();
    setState(() {
      _showVolumeCountdown = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<AstraBloc, AstraState>(
      listener: (context, state) {
        // Reset button press state when recording state changes to idle
        if (_previousRecordingState != state.recordingState) {
          _previousRecordingState = state.recordingState;
          if (state.recordingState == RecordingState.idle) {
            // Reset button press state when recording completes
            if (_isButtonPressed) {
              setState(() => _isButtonPressed = false);
            }
          }
        }
        
        // Show error snackbar
        if (state.status == AppStatus.error && state.errorMessage != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(state.errorMessage!),
              backgroundColor: AstraTheme.dangerColor,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      },
      builder: (context, state) {
        // Show loading overlay for initialization states
        if (_shouldShowLoadingOverlay(state.status)) {
          return Scaffold(
            body: LoadingOverlayWidget(
              status: state.status,
              downloadProgress: state.downloadProgress,
              errorMessage: state.errorMessage,
              onRetry: () =>
                  context.read<AstraBloc>().add(const InitializeApp()),
            ),
          );
        }

        // Show volume countdown overlay when holding volume button
        if (_showVolumeCountdown) {
          return Scaffold(
            body: VolumeCountdownOverlay(
              secondsRemaining: _countdownSeconds,
              onCancel: _cancelVolumeCountdown,
            ),
          );
        }

        // Show morse code overlay when haptic is playing
        if (state.showMorseOverlay) {
          return Scaffold(
            body: Stack(
              children: [
                // Main content behind
                SafeArea(child: _buildMainContent(context, state)),
                // Morse overlay on top
                MorseCodeOverlayWidget(
                  morsePattern: state.currentMorsePattern,
                  label: state.currentMorseLabel,
                  onDismiss: () {
                    context.read<AstraBloc>().add(const HideMorseOverlay());
                  },
                ),
              ],
            ),
          );
        }

        // Show recording overlay when recording
        if (state.recordingState != RecordingState.idle) {
          // Check if camera controller is valid before showing preview
          final showPreview = state.showCameraPreview && 
                              state.cameraController != null &&
                              state.isCameraReady;
          
          return Scaffold(
            body: Stack(
              children: [
                // Camera preview (shown during recording, only if controller is valid)
                if (showPreview)
                  CameraPreviewWidget(
                    controller: state.cameraController,
                    isAnalyzing: state.recordingState == RecordingState.recording,
                    hasDanger: false,
                    dangerLevel: 0,
                  )
                else
                  // Show placeholder when camera not ready
                  Container(
                    color: Colors.black,
                    child: const Center(
                      child: CircularProgressIndicator(color: Colors.white),
                    ),
                  ),
                // Recording overlay
                RecordingOverlayWidget(
                  recordingState: state.recordingState,
                  secondsElapsed: state.recordingSecondsElapsed,
                  totalSeconds: state.recordingTotalSeconds,
                  onCancel: () {
                    context.read<AstraBloc>().add(const StopRecording());
                  },
                ),
              ],
            ),
          );
        }

        return Scaffold(
          body: SafeArea(child: _buildMainContent(context, state)),
        );
      },
    );
  }

  bool _shouldShowLoadingOverlay(AppStatus status) {
    return status == AppStatus.initial ||
        status == AppStatus.loading ||
        status == AppStatus.modelDownloading ||
        status == AppStatus.modelInitializing ||
        status == AppStatus.error;
  }

  Widget _buildMainContent(BuildContext context, AstraState state) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [AstraTheme.backgroundColor, Color(0xFF0A0F1A)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
      ),
      child: Column(
        children: [
          // App bar
          _buildAppBar(context),
          
          // Main content
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  // Big record button (replaces camera preview)
                  _buildRecordButton(context, state),
                  const SizedBox(height: 24),

                  // Danger indicator (if analysis exists)
                  if (state.currentAnalysis != null) ...[
                    DangerIndicatorWidget(
                      dangerInfo: state.currentAnalysis!.dangerInfo,
                      animate: false,
                    ),
                    const SizedBox(height: 20),
                  ] else ...[
                    DangerIndicatorWidget(
                      dangerInfo: DangerInfo.safe(),
                      animate: false,
                    ),
                    const SizedBox(height: 20),
                  ],

                  // Scene description
                  SceneDescriptionWidget(
                    analysis: state.currentAnalysis,
                    isAnalyzing: state.recordingState == RecordingState.processing,
                    isStreaming: state.isStreaming,
                    streamingText: state.streamingText,
                    isProcessingFrame: state.isProcessingFrame,
                  ),
                  const SizedBox(height: 20),

                  // Instructions
                  _buildInstructions(),
                  const SizedBox(height: 20),

                  // Status bar
                  _buildStatusBar(state),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAppBar(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            child: Image.asset('assets/icons/ic_launcher.png', width: 40, height: 40),
          ),
          const SizedBox(width: 12),
          const Text(
            'ASTRA',
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              letterSpacing: 4,
              color: AstraTheme.textPrimary,
            ),
          ),
          const Spacer(),
          IconButton(
            icon: const Icon(Icons.settings_outlined, color: Colors.white),
            onPressed: () => _openSettings(context),
          ),
        ],
      ),
    );
  }

  /// Big central button to trigger recording
  Widget _buildRecordButton(BuildContext context, AstraState state) {
    // Use ONLY BLoC state for visual feedback (not local _isButtonPressed)
    final recordingState = state.recordingState;
    final isIdle = recordingState == RecordingState.idle;
    final isPreparing = recordingState == RecordingState.preparing;
    final isRecording = recordingState == RecordingState.recording;
    final isProcessing = recordingState == RecordingState.processing;
    
    // Button is active if preparing or recording
    final isActive = isPreparing || isRecording;
    
    // Determine button text and icon based on BLoC state
    String buttonText;
    IconData buttonIcon;
    List<Color> buttonColors;
    
    if (isProcessing) {
      buttonText = 'ANALYZING...';
      buttonIcon = Icons.psychology;
      buttonColors = [Colors.orange, Colors.orange.shade700];
    } else if (isRecording) {
      buttonText = 'RECORDING...\n${state.recordingSecondsElapsed}/${state.recordingTotalSeconds}s';
      buttonIcon = Icons.fiber_manual_record;
      buttonColors = [Colors.red, Colors.red.shade700];
    } else if (isPreparing) {
      buttonText = 'STARTING...';
      buttonIcon = Icons.camera;
      buttonColors = [Colors.amber, Colors.amber.shade700];
    } else {
      // Idle state
      buttonText = 'HOLD TO\nRECORD';
      buttonIcon = Icons.videocam;
      buttonColors = [AstraTheme.primaryColor, AstraTheme.secondaryColor];
    }
    
    // Only allow interaction when idle
    final canInteract = isIdle;
    
    return GestureDetector(
      onLongPressStart: canInteract ? (_) {
        setState(() => _isButtonPressed = true);
        HapticFeedback.heavyImpact();
        // Start recording after a brief delay
        Future.delayed(const Duration(milliseconds: 300), () {
          if (_isButtonPressed && mounted) {
            context.read<AstraBloc>().add(const VolumeButtonLongPressStarted());
          }
        });
      } : null,
      onLongPressEnd: (_) {
        setState(() => _isButtonPressed = false);
      },
      onTap: canInteract ? () {
        HapticFeedback.mediumImpact();
        // Show hint to long press
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Long press the button to start recording'),
            duration: Duration(seconds: 2),
          ),
        );
      } : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: 200,
        height: 200,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            colors: buttonColors,
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          boxShadow: [
            BoxShadow(
              color: buttonColors.first.withValues(alpha: 0.4),
              blurRadius: isActive || isProcessing ? 30 : 20,
              spreadRadius: isActive || isProcessing ? 10 : 5,
            ),
          ],
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (isProcessing)
              const SizedBox(
                width: 50,
                height: 50,
                child: CircularProgressIndicator(
                  color: Colors.white,
                  strokeWidth: 3,
                ),
              )
            else if (isRecording)
              // Pulsing record icon
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 1.0, end: 1.2),
                duration: const Duration(milliseconds: 500),
                builder: (context, scale, child) {
                  return Transform.scale(
                    scale: scale,
                    child: Icon(buttonIcon, size: 60, color: Colors.white),
                  );
                },
              )
            else
              Icon(buttonIcon, size: 60, color: Colors.white),
            const SizedBox(height: 8),
            Text(
              buttonText,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: Colors.white,
                letterSpacing: 1,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInstructions() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AstraTheme.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AstraTheme.primaryColor.withValues(alpha: 0.3),
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Icon(Icons.info_outline, color: AstraTheme.primaryColor, size: 24),
              const SizedBox(width: 12),
              const Text(
                'How to Use',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: AstraTheme.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _buildInstructionStep(
            '1',
            'Long press the button above for 2 seconds',
            Icons.touch_app,
          ),
          const SizedBox(height: 12),
          _buildInstructionStep(
            '2',
            'Point camera at your surroundings',
            Icons.camera_alt,
          ),
          const SizedBox(height: 12),
          _buildInstructionStep(
            '3',
            'Wait for 4 second recording to complete',
            Icons.timer,
          ),
          const SizedBox(height: 12),
          _buildInstructionStep(
            '4',
            'AI will describe the scene and alert dangers',
            Icons.record_voice_over,
          ),
        ],
      ),
    );
  }

  Widget _buildInstructionStep(String number, String text, IconData icon) {
    return Row(
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: AstraTheme.primaryColor.withValues(alpha: 0.2),
          ),
          child: Center(
            child: Text(
              number,
              style: TextStyle(
                color: AstraTheme.primaryColor,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Icon(icon, color: AstraTheme.textSecondary, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: AstraTheme.textSecondary,
              fontSize: 14,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStatusBar(AstraState state) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: AstraTheme.cardColor.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _buildStatusItem(
            icon: Icons.camera_alt,
            label: 'Camera',
            isActive: state.isCameraReady,
          ),
          _buildStatusItem(
            icon: Icons.psychology,
            label: 'Model',
            isActive:
                state.status == AppStatus.ready ||
                state.status == AppStatus.analyzing,
          ),
          _buildStatusItem(
            icon: Icons.analytics,
            label: 'Analyses',
            value: state.analysisCount.toString(),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusItem({
    required IconData icon,
    required String label,
    bool? isActive,
    String? value,
  }) {
    final color = isActive == true
        ? AstraTheme.safeColor
        : (isActive == false
              ? AstraTheme.textSecondary
              : AstraTheme.primaryColor);

    return Column(
      children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(height: 4),
        Text(
          value ?? label,
          style: TextStyle(
            color: color,
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  void _openSettings(BuildContext context) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (context) => const SettingsPage()));
  }
}
