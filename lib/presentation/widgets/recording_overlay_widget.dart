import 'package:flutter/material.dart';

import '../bloc/astra_state.dart';
import '../theme/app_theme.dart';

/// Overlay widget shown during video recording
/// Displays volume icon, timer, and recording status
class RecordingOverlayWidget extends StatelessWidget {
  final RecordingState recordingState;
  final int secondsElapsed;
  final int totalSeconds;
  final VoidCallback? onCancel;

  const RecordingOverlayWidget({
    super.key,
    required this.recordingState,
    required this.secondsElapsed,
    required this.totalSeconds,
    this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    if (recordingState == RecordingState.idle) {
      return const SizedBox.shrink();
    }

    return Container(
      color: Colors.black.withValues(alpha: 0.85),
      child: SafeArea(
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Recording icon with animation
              _buildRecordingIcon(),
              const SizedBox(height: 32),

              // Status text
              _buildStatusText(),
              const SizedBox(height: 24),

              // Timer display
              _buildTimer(),
              const SizedBox(height: 32),

              // Progress bar
              _buildProgressBar(),
              const SizedBox(height: 48),

              // Instructions
              _buildInstructions(),
              const SizedBox(height: 32),

              // Cancel button (only during recording)
              if (recordingState == RecordingState.recording && onCancel != null)
                _buildCancelButton(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRecordingIcon() {
    final isRecording = recordingState == RecordingState.recording;
    final isProcessing = recordingState == RecordingState.processing;

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 1.0, end: isRecording ? 1.2 : 1.0),
      duration: const Duration(milliseconds: 500),
      builder: (context, scale, child) {
        return Transform.scale(
          scale: scale,
          child: Container(
            width: 120,
            height: 120,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isProcessing
                  ? AstraTheme.primaryColor.withValues(alpha: 0.3)
                  : (isRecording ? Colors.red.withValues(alpha: 0.3) : AstraTheme.warningColor.withValues(alpha: 0.3)),
              border: Border.all(
                color: isProcessing
                    ? AstraTheme.primaryColor
                    : (isRecording ? Colors.red : AstraTheme.warningColor),
                width: 3,
              ),
            ),
            child: Icon(
              isProcessing
                  ? Icons.psychology
                  : (isRecording ? Icons.videocam : Icons.volume_up),
              size: 60,
              color: isProcessing
                  ? AstraTheme.primaryColor
                  : (isRecording ? Colors.red : AstraTheme.warningColor),
            ),
          ),
        );
      },
    );
  }

  Widget _buildStatusText() {
    String text;
    Color color;

    switch (recordingState) {
      case RecordingState.preparing:
        text = 'PREPARING...';
        color = AstraTheme.warningColor;
        break;
      case RecordingState.recording:
        text = '● RECORDING';
        color = Colors.red;
        break;
      case RecordingState.processing:
        text = 'ANALYZING SCENE...';
        color = AstraTheme.primaryColor;
        break;
      default:
        text = '';
        color = Colors.white;
    }

    return Text(
      text,
      style: TextStyle(
        fontSize: 24,
        fontWeight: FontWeight.bold,
        color: color,
        letterSpacing: 2,
      ),
    );
  }

  Widget _buildTimer() {
    final remaining = totalSeconds - secondsElapsed;
    final minutes = remaining ~/ 60;
    final secs = remaining % 60;
    final timeString = '${minutes.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';

    return Column(
      children: [
        Text(
          timeString,
          style: const TextStyle(
            fontSize: 72,
            fontWeight: FontWeight.w300,
            color: Colors.white,
            fontFamily: 'monospace',
          ),
        ),
        const SizedBox(height: 8),
        Text(
          recordingState == RecordingState.recording
              ? 'seconds remaining'
              : 'processing...',
          style: TextStyle(
            fontSize: 14,
            color: Colors.white.withValues(alpha: 0.7),
          ),
        ),
      ],
    );
  }

  Widget _buildProgressBar() {
    final progress = totalSeconds > 0 ? secondsElapsed / totalSeconds : 0.0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 48),
      child: Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 8,
              backgroundColor: Colors.white.withValues(alpha: 0.2),
              valueColor: AlwaysStoppedAnimation<Color>(
                recordingState == RecordingState.processing
                    ? AstraTheme.primaryColor
                    : Colors.red,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '${(progress * 100).toInt()}%',
            style: TextStyle(
              fontSize: 14,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInstructions() {
    String instruction;
    IconData icon;

    switch (recordingState) {
      case RecordingState.preparing:
        instruction = 'Keep holding volume button...';
        icon = Icons.touch_app;
        break;
      case RecordingState.recording:
        instruction = 'Point camera at your surroundings';
        icon = Icons.camera_alt;
        break;
      case RecordingState.processing:
        instruction = 'AI is analyzing the scene...';
        icon = Icons.auto_awesome;
        break;
      default:
        instruction = '';
        icon = Icons.info;
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, color: Colors.white.withValues(alpha: 0.7), size: 20),
        const SizedBox(width: 12),
        Text(
          instruction,
          style: TextStyle(
            fontSize: 16,
            color: Colors.white.withValues(alpha: 0.7),
          ),
        ),
      ],
    );
  }

  Widget _buildCancelButton() {
    return TextButton.icon(
      onPressed: onCancel,
      icon: const Icon(Icons.close, color: Colors.white70),
      label: const Text(
        'Cancel',
        style: TextStyle(color: Colors.white70, fontSize: 16),
      ),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        backgroundColor: Colors.white.withValues(alpha: 0.1),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
        ),
      ),
    );
  }
}

