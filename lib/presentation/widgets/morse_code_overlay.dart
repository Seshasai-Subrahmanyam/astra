import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/constants/app_constants.dart';

/// Global key to control MorseCodeOverlay from anywhere
class MorseCodeOverlayController {
  static final MorseCodeOverlayController _instance = MorseCodeOverlayController._internal();
  factory MorseCodeOverlayController() => _instance;
  MorseCodeOverlayController._internal();

  OverlayEntry? _overlayEntry;
  
  /// Show morse code overlay
  void show(BuildContext context, String morsePattern, {String? label}) {
    hide(); // Hide any existing overlay
    
    _overlayEntry = OverlayEntry(
      builder: (context) => MorseCodeOverlayWidget(
        morsePattern: morsePattern,
        label: label,
        onDismiss: hide,
      ),
    );
    
    Overlay.of(context).insert(_overlayEntry!);
  }
  
  /// Hide the overlay
  void hide() {
    _overlayEntry?.remove();
    _overlayEntry = null;
  }
}

/// Overlay widget showing morse code pattern during haptic feedback
/// Full black background with white container showing the pattern
class MorseCodeOverlayWidget extends StatefulWidget {
  final String morsePattern;
  final String? label;
  final VoidCallback? onDismiss;
  final Duration displayDuration;

  const MorseCodeOverlayWidget({
    super.key,
    required this.morsePattern,
    this.label,
    this.onDismiss,
    this.displayDuration = const Duration(seconds: 3),
  });

  @override
  State<MorseCodeOverlayWidget> createState() => _MorseCodeOverlayWidgetState();
}

class _MorseCodeOverlayWidgetState extends State<MorseCodeOverlayWidget>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _fadeAnimation;
  late Animation<double> _scaleAnimation;
  Timer? _dismissTimer;
  int _currentSymbolIndex = 0;
  Timer? _symbolTimer;

  @override
  void initState() {
    super.initState();
    
    _controller = AnimationController(
      duration: const Duration(milliseconds: 300),
      vsync: this,
    );
    
    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOut),
    );
    
    _scaleAnimation = Tween<double>(begin: 0.8, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOutBack),
    );
    
    _controller.forward();
    
    // Animate through morse symbols
    _startSymbolAnimation();
    
    // Auto dismiss after duration
    _dismissTimer = Timer(widget.displayDuration, _dismiss);
  }

  void _startSymbolAnimation() {
    if (widget.morsePattern.isEmpty) return;
    
    _symbolTimer = Timer.periodic(
      Duration(milliseconds: MorseCode.dotDuration + MorseCode.symbolGap),
      (timer) {
        if (_currentSymbolIndex < widget.morsePattern.length - 1) {
          setState(() {
            _currentSymbolIndex++;
          });
        } else {
          timer.cancel();
        }
      },
    );
  }

  void _dismiss() {
    _controller.reverse().then((_) {
      widget.onDismiss?.call();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _dismissTimer?.cancel();
    _symbolTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Opacity(
          opacity: _fadeAnimation.value,
          child: Material(
            color: Colors.black.withValues(alpha: 0.9),
            child: InkWell(
              onTap: _dismiss,
              child: Center(
                child: Transform.scale(
                  scale: _scaleAnimation.value,
                  child: _buildMorseContainer(),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildMorseContainer() {
    return Container(
      margin: const EdgeInsets.all(32),
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: Colors.white.withValues(alpha: 0.3),
            blurRadius: 30,
            spreadRadius: 5,
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Label (e.g., "DANGER", "SAFE", "PERSON")
          if (widget.label != null) ...[
            Text(
              widget.label!.toUpperCase(),
              style: const TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                color: Colors.black87,
                letterSpacing: 4,
              ),
            ),
            const SizedBox(height: 24),
          ],
          
          // Morse code visual
          _buildMorseVisual(),
          const SizedBox(height: 24),
          
          // Morse pattern text
          Text(
            widget.morsePattern,
            style: const TextStyle(
              fontSize: 32,
              fontWeight: FontWeight.w300,
              color: Colors.black54,
              letterSpacing: 8,
              fontFamily: 'monospace',
            ),
          ),
          const SizedBox(height: 16),
          
          // Haptic indicator
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildPulsingIcon(),
              const SizedBox(width: 12),
              const Text(
                'HAPTIC FEEDBACK',
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.black45,
                  letterSpacing: 2,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMorseVisual() {
    final symbols = widget.morsePattern.split('');
    
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 12,
      runSpacing: 12,
      children: List.generate(symbols.length, (index) {
        final symbol = symbols[index];
        final isActive = index <= _currentSymbolIndex;
        
        if (symbol == '.') {
          return _buildDot(isActive);
        } else if (symbol == '-') {
          return _buildDash(isActive);
        } else {
          return const SizedBox(width: 16); // Space
        }
      }),
    );
  }

  Widget _buildDot(bool isActive) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isActive ? Colors.black : Colors.grey.shade300,
        boxShadow: isActive
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.3),
                  blurRadius: 8,
                  spreadRadius: 2,
                ),
              ]
            : null,
      ),
    );
  }

  Widget _buildDash(bool isActive) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: 48,
      height: 24,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: isActive ? Colors.black : Colors.grey.shade300,
        boxShadow: isActive
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.3),
                  blurRadius: 8,
                  spreadRadius: 2,
                ),
              ]
            : null,
      ),
    );
  }

  Widget _buildPulsingIcon() {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.8, end: 1.2),
      duration: const Duration(milliseconds: 500),
      builder: (context, value, child) {
        return Transform.scale(
          scale: value,
          child: const Icon(
            Icons.vibration,
            color: Colors.black54,
            size: 20,
          ),
        );
      },
      onEnd: () {
        // Restart animation
        if (mounted) setState(() {});
      },
    );
  }
}

/// Helper function to get label for morse pattern
String getMorseLabelFromPattern(String pattern) {
  if (pattern == MorseCode.danger) return 'DANGER';
  if (pattern == MorseCode.vehicle) return 'VEHICLE';
  if (pattern == MorseCode.water) return 'WATER';
  if (pattern == MorseCode.road) return 'ROAD';
  if (pattern == MorseCode.obstacle) return 'OBSTACLE';
  if (pattern == MorseCode.person) return 'PERSON';
  if (pattern == MorseCode.safe) return 'SAFE';
  return 'ALERT';
}

