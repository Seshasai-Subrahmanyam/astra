import 'package:flutter/material.dart';

/// Overlay widget shown when volume up button is held
/// Shows countdown until recording starts (3 seconds)
/// Designed for DeafBlind accessibility with high contrast
class VolumeCountdownOverlay extends StatelessWidget {
  final int secondsRemaining;
  final VoidCallback? onCancel;
  
  const VolumeCountdownOverlay({
    super.key,
    required this.secondsRemaining,
    this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.9),
      child: SafeArea(
        child: GestureDetector(
          onTap: onCancel, // Tap anywhere to cancel
          behavior: HitTestBehavior.opaque,
          child: Container(
            width: double.infinity,
            height: double.infinity,
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Volume icon with pulse animation
                _buildPulsingIcon(),
                
                const SizedBox(height: 40),
                
                // Countdown number
                _buildCountdownNumber(),
                
                const SizedBox(height: 24),
                
                // Progress indicator
                _buildProgressIndicator(),
                
                const SizedBox(height: 40),
                
                // Instruction text
                _buildInstructionText(),
                
                const SizedBox(height: 60),
                
                // Cancel hint
                _buildCancelHint(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPulsingIcon() {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 1.0, end: 1.15),
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeInOut,
      builder: (context, scale, child) {
        return Transform.scale(
          scale: scale,
          child: Container(
            width: 120,
            height: 120,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white,
              boxShadow: [
                BoxShadow(
                  color: Colors.white.withValues(alpha: 0.3),
                  blurRadius: 30,
                  spreadRadius: 10,
                ),
              ],
            ),
            child: const Icon(
              Icons.volume_up_rounded,
              size: 70,
              color: Colors.black,
            ),
          ),
        );
      },
    );
  }

  Widget _buildCountdownNumber() {
    return Text(
      '$secondsRemaining',
      style: const TextStyle(
        fontSize: 120,
        fontWeight: FontWeight.w900,
        color: Colors.white,
        letterSpacing: -4,
        height: 1,
      ),
    );
  }

  Widget _buildProgressIndicator() {
    const totalSeconds = 2;  // Matches longPressDuration
    final progress = (totalSeconds - secondsRemaining) / totalSeconds;
    
    return Container(
      width: 200,
      height: 8,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(4),
      ),
      child: FractionallySizedBox(
        alignment: Alignment.centerLeft,
        widthFactor: progress,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
    );
  }

  Widget _buildInstructionText() {
    return Column(
      children: [
        const Text(
          'HOLD VOLUME UP',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.bold,
            color: Colors.white,
            letterSpacing: 3,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Recording will start in $secondsRemaining seconds',
          style: TextStyle(
            fontSize: 16,
            color: Colors.white.withValues(alpha: 0.7),
          ),
        ),
      ],
    );
  }

  Widget _buildCancelHint() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.white.withValues(alpha: 0.3)),
        borderRadius: BorderRadius.circular(30),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.touch_app,
            color: Colors.white.withValues(alpha: 0.7),
            size: 20,
          ),
          const SizedBox(width: 8),
          Text(
            'Tap anywhere to cancel',
            style: TextStyle(
              fontSize: 14,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
        ],
      ),
    );
  }
}

