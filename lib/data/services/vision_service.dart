import 'dart:io';

import 'package:cactus/cactus.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/constants/app_constants.dart';
import '../../core/errors/exceptions.dart';
import '../../core/utils/danger_detector.dart';
import '../../domain/entities/app_state.dart';
import 'tool_definitions.dart';

/// Callback for streaming response chunks
typedef StreamingCallback = void Function(String chunk, bool isComplete);

/// Flag to track if currently analyzing
bool _isCurrentlyAnalyzing = false;

/// Result of scene analysis with tool calls
class VisionAnalysisResult {
  final String response;
  final List<ToolCall> toolCalls;
  final bool success;
  final DangerInfo? parsedDangerInfo;
  final List<String> detectedObjects;
  final double? tokensPerSecond;
  final int? timeToFirstTokenMs;
  final String morsePattern;

  const VisionAnalysisResult({
    required this.response,
    required this.toolCalls,
    required this.success,
    this.parsedDangerInfo,
    this.detectedObjects = const [],
    this.tokensPerSecond,
    this.timeToFirstTokenMs,
    this.morsePattern = '',
  });

  /// Check if any danger tool was called
  bool get hasDangerAlert => toolCalls.any(
    (t) => t.name == 'detect_danger' || t.name == 'alert_danger',
  );

  /// Get effective danger info (from tools or parsed from response)
  DangerInfo get effectiveDangerInfo => parsedDangerInfo ?? DangerInfo.safe();

  /// Convert tool call to parsed result
  static ToolCallResult parseToolCall(ToolCall call) {
    return ToolCallResult(toolName: call.name, arguments: call.arguments);
  }
}

/// DeafBlind Navigation Assistant Prompt
/// SIMPLIFIED for TTS - only 2 short sentences
/// No special characters, no formatting, no emojis
const String _deafBlindPrompt = '''Describe this image in exactly 2 short sentences for a blind person.

Sentence 1: Say where they are and what is around them.
Sentence 2: Say if it is SAFE or DANGER and what they should do.

RULES:
- Maximum 2 sentences total
- Use simple everyday words only
- No special characters or symbols
- No bullet points or lists
- No markdown or formatting
- No emojis
- No code blocks
- No asterisks or stars

GOOD EXAMPLES:
"You are in a bedroom with a bed on your left and a window ahead. Safe area, you can walk forward."
"You are on a sidewalk with cars parked on the right. Safe to walk, stay on the left side."
"You are near a road with traffic. Danger, stop and do not cross."

BAD (too long, has formatting):
"**Location**: You are in a kitchen. **Safety**: Safe. **Guidance**: Walk forward."

Just give me 2 plain sentences, nothing else.''';

/// Service for handling vision model operations using Cactus SDK
/// OPTIMIZED for DeafBlind real-time assistance
/// 
/// Key optimizations:
/// - Fast mode: Skip tool LLM for real-time responsiveness
/// - Short prompts: Faster processing
/// - Priority-based alerts: Danger first
/// - Morse code: Immediate haptic feedback
class VisionService {
  CactusLM? _visionLM;
  CactusLM? _toolLM;
  bool _isVisionInitialized = false;
  bool _isToolLMInitialized = false;
  
  /// Reusable temp file path
  String? _tempFilePath;

  bool get isInitialized => _isVisionInitialized;
  bool get isToolLMReady => _isToolLMInitialized;

  /// Initialize CactusLM instances
  void _ensureInstances() {
    _visionLM ??= CactusLM(enableToolFiltering: false);
    if (!VisionConfig.useFastMode) {
      _toolLM ??= CactusLM(enableToolFiltering: true);
    }
  }

  /// Download models with progress callback
  Future<void> downloadModel({
    required void Function(ModelDownloadProgress) onProgress,
  }) async {
    try {
      _ensureInstances();

      final models = await _visionLM!.getModels();
      final existingVision = models.where((m) => m.slug == VisionConfig.visionModel);
      
      bool visionComplete = existingVision.isNotEmpty && existingVision.first.isDownloaded;
      bool toolComplete = VisionConfig.useFastMode; // Skip if fast mode

      if (!VisionConfig.useFastMode) {
        final existingTool = models.where((m) => m.slug == VisionConfig.toolCallingModel);
        toolComplete = existingTool.isNotEmpty && existingTool.first.isDownloaded;
      }

      // Download vision model
      if (!visionComplete) {
        debugPrint('Downloading vision model: ${VisionConfig.visionModel}');
        onProgress(ModelDownloadProgress(
          progress: 0.0,
          status: 'Downloading Vision Model...',
          isComplete: false,
        ));

        await _visionLM!.downloadModel(
          model: VisionConfig.visionModel,
          downloadProcessCallback: (progress, status, isError) {
            if (isError) throw ModelDownloadException(message: status);
            final overallProgress = VisionConfig.useFastMode
                ? (progress ?? 0)
                : (progress ?? 0) * 0.5;
            onProgress(ModelDownloadProgress(
              progress: overallProgress,
              status: 'Vision: $status',
              isComplete: false,
            ));
          },
        );
        visionComplete = true;
        debugPrint('Vision model downloaded');
      } else {
        onProgress(ModelDownloadProgress(
          progress: VisionConfig.useFastMode ? 1.0 : 0.5,
          status: 'Vision Model: Ready',
          isComplete: VisionConfig.useFastMode,
        ));
      }

      // Download tool LLM (skip if fast mode)
      if (!VisionConfig.useFastMode && !toolComplete) {
        debugPrint('Downloading tool model: ${VisionConfig.toolCallingModel}');
        onProgress(ModelDownloadProgress(
          progress: 0.5,
          status: 'Downloading Tool Model...',
          isComplete: false,
        ));

        await _toolLM!.downloadModel(
          model: VisionConfig.toolCallingModel,
          downloadProcessCallback: (progress, status, isError) {
            if (isError) throw ModelDownloadException(message: status);
            onProgress(ModelDownloadProgress(
              progress: 0.5 + (progress ?? 0) * 0.5,
              status: 'Tool: $status',
              isComplete: progress != null && progress >= 1.0,
            ));
          },
        );
        debugPrint('Tool model downloaded');
      }

      onProgress(ModelDownloadProgress(
        progress: 1.0,
        status: 'Models ready',
        isComplete: true,
      ));
    } on ModelDownloadException catch (e) {
      debugPrint('Model download exception: ${e.message}');
      throw ModelDownloadException(
        message: 'Download failed. Please check your internet connection and try again.',
      );
    } catch (e) {
      debugPrint('Model download error: $e');
      throw ModelDownloadException(
        message: 'Unable to download AI models. Please check your internet connection and try again.',
      );
    }
  }

  /// Initialize models for inference
  Future<void> initializeModel() async {
    _ensureInstances();

    try {
      debugPrint('Initializing vision model...');
      await _visionLM!.initializeModel(
        params: CactusInitParams(
          model: VisionConfig.visionModel,
          contextSize: VisionConfig.contextSize,
        ),
      );
      _isVisionInitialized = true;
      debugPrint('Vision model ready');

      // Initialize tool LLM (skip if fast mode)
      if (!VisionConfig.useFastMode) {
        debugPrint('Initializing tool model...');
        await _toolLM!.initializeModel(
          params: CactusInitParams(
            model: VisionConfig.toolCallingModel,
            contextSize: VisionConfig.contextSize,
          ),
        );
        _isToolLMInitialized = true;
        debugPrint('Tool model ready');
      }

      // Pre-create temp file path
      final tempDir = await getTemporaryDirectory();
      _tempFilePath = '${tempDir.path}/astra_frame.jpg';
    } catch (e) {
      _isVisionInitialized = false;
      _isToolLMInitialized = false;
      throw VisionException(message: 'Init failed: $e');
    }
  }

  /// Check if currently analyzing
  bool get isAnalyzing => _isCurrentlyAnalyzing;

  /// Analyze multiple images for DeafBlind assistance
  /// Uses multiple frames captured during recording for better accuracy
  /// Falls back to single image if multiple frames not available
  Future<VisionAnalysisResult> analyzeMultipleImages(
    List<Uint8List> imageBytesList, {
    StreamingCallback? onStreamChunk,
  }) async {
    if (imageBytesList.isEmpty) {
      throw VisionException(message: 'No images provided');
    }
    
    // If only one image, use regular analysis
    if (imageBytesList.length == 1) {
      debugPrint('📸 Single image provided, using standard analysis');
      return analyzeImageWithTools(imageBytesList.first, onStreamChunk: onStreamChunk);
    }
    
    // Wait for previous analysis to complete
    if (_isCurrentlyAnalyzing) {
      debugPrint('⏳ Waiting - previous analysis in progress');
      throw VisionException(message: 'Analysis in progress');
    }

    if (!_isVisionInitialized || _visionLM == null) {
      throw VisionException(message: 'Not initialized');
    }

    _isCurrentlyAnalyzing = true;
    final startTime = DateTime.now();
    final tempDir = await getTemporaryDirectory();
    final List<String> imagePaths = [];

    try {
      debugPrint('🎬 Starting MULTI-FRAME scene analysis (${imageBytesList.length} frames)...');
      
      // Save all images to temp files
      for (int i = 0; i < imageBytesList.length; i++) {
        final bytes = imageBytesList[i];
        final path = '${tempDir.path}/frame_${startTime.millisecondsSinceEpoch}_$i.jpg';
        
        final imageFile = File(path);
        await imageFile.writeAsBytes(bytes);
        
        final fileExists = await imageFile.exists();
        final fileSize = fileExists ? await imageFile.length() : 0;
        
        if (fileExists && fileSize > 0) {
          imagePaths.add(path);
          debugPrint('💾 Frame ${i + 1}: $path (${fileSize} bytes)');
        } else {
          debugPrint('⚠️ Frame ${i + 1} failed to save');
        }
      }
      
      if (imagePaths.isEmpty) {
        throw VisionException(message: 'Failed to save any image files');
      }
      
      debugPrint('📸 Saved ${imagePaths.length} frames for analysis');

      // Create multi-frame prompt
      final multiFramePrompt = '''$_deafBlindPrompt

IMPORTANT: You are analyzing ${imagePaths.length} sequential frames captured over 6 seconds.
Look at ALL frames to:
1. Detect if anything is MOVING (vehicles, people, objects)
2. See how the scene changes over time
3. Identify any approaching hazards

If you see the same vehicle in multiple frames but in different positions = MOVING VEHICLE = DANGER!
If vehicle position is same in all frames = PARKED VEHICLE = SAFE landmark.''';

      // Stream vision response with multiple images
      debugPrint('🤖 Sending ${imagePaths.length} frames to vision model: ${VisionConfig.visionModel}');
      final streamResult = await _visionLM!.generateCompletionStream(
        messages: [
          ChatMessage(
            content: multiFramePrompt,
            role: 'user',
            images: imagePaths,  // Pass all frame paths
          ),
        ],
        params: CactusCompletionParams(maxTokens: VisionConfig.visionMaxTokens),
      );

      // Stream chunks to UI immediately as they arrive
      final buffer = StringBuffer();
      int chunkCount = 0;
      
      debugPrint('📡 Starting multi-frame stream...');
      await for (final chunk in streamResult.stream) {
        chunkCount++;
        buffer.write(chunk);
        onStreamChunk?.call(buffer.toString(), false);
        
        if (chunkCount <= 3) {
          debugPrint('📦 Chunk $chunkCount: "$chunk"');
        }
      }

      final result = await streamResult.result;
      final rawResponse = buffer.toString();
      
      final elapsed = DateTime.now().difference(startTime).inMilliseconds;
      debugPrint('✅ Multi-frame analysis complete: $elapsed ms, ${result.tokensPerSecond.toStringAsFixed(0)} tok/s');
      debugPrint('📝 RAW Response: $rawResponse');
      
      final cleanedResponse = _cleanResponse(rawResponse);
      debugPrint('🧹 Cleaned Response: $cleanedResponse');

      // Parse danger and objects
      final dangerInfo = DangerDetector.analyzeScene(cleanedResponse);
      final objects = _extractObjects(cleanedResponse);
      final morsePattern = _generateMorseForContext(dangerInfo, objects);

      // Notify completion
      onStreamChunk?.call(cleanedResponse, true);

      // Clean up temp files
      for (final path in imagePaths) {
        _cleanupFile(path);
      }

      // Use tool LLM if enabled
      if (!VisionConfig.useFastMode && _isToolLMInitialized && _toolLM != null) {
        final toolResult = await _processWithToolLLM(
          cleanedResponse,
          dangerInfo,
          objects,
          morsePattern,
          result.tokensPerSecond,
          result.timeToFirstTokenMs.toInt(),
        );
        _isCurrentlyAnalyzing = false;
        return toolResult;
      }

      _isCurrentlyAnalyzing = false;
      return VisionAnalysisResult(
        response: cleanedResponse,
        toolCalls: [],
        success: true,
        parsedDangerInfo: dangerInfo,
        detectedObjects: objects,
        tokensPerSecond: result.tokensPerSecond,
        timeToFirstTokenMs: result.timeToFirstTokenMs.toInt(),
        morsePattern: morsePattern,
      );
    } catch (e) {
      _isCurrentlyAnalyzing = false;
      // Clean up temp files on error
      for (final path in imagePaths) {
        _cleanupFile(path);
      }
      debugPrint('❌ Multi-frame analysis error: $e');
      throw VisionException(message: 'Multi-frame analysis failed: $e');
    }
  }

  /// Analyze single image for DeafBlind assistance - STREAMING with scene completion
  Future<VisionAnalysisResult> analyzeImageWithTools(
    Uint8List imageBytes, {
    StreamingCallback? onStreamChunk,
  }) async {
    // Wait for previous analysis to complete
    if (_isCurrentlyAnalyzing) {
      debugPrint('⏳ Waiting - previous analysis in progress');
      throw VisionException(message: 'Analysis in progress');
    }

    if (!_isVisionInitialized || _visionLM == null) {
      throw VisionException(message: 'Not initialized');
    }

    _isCurrentlyAnalyzing = true;
    final startTime = DateTime.now();
    
    String tempPath = _tempFilePath ?? 
        '${(await getTemporaryDirectory()).path}/frame_${startTime.millisecondsSinceEpoch}.jpg';

    try {
      debugPrint('🎬 Starting single-frame scene analysis...');
      debugPrint('📊 Image size: ${imageBytes.length} bytes');

      // Save image to file (required by Cactus SDK)
      final imageFile = File(tempPath);
      await imageFile.writeAsBytes(imageBytes);
      
      // Verify image was saved correctly
      final savedFile = File(tempPath);
      final fileExists = await savedFile.exists();
      final fileSize = fileExists ? await savedFile.length() : 0;
      debugPrint('💾 Saved image: $tempPath, exists: $fileExists, size: $fileSize bytes');
      
      if (!fileExists || fileSize == 0) {
        throw VisionException(message: 'Failed to save image file');
      }

      // Stream vision response - LIVE streaming to UI
      debugPrint('🤖 Sending to vision model: ${VisionConfig.visionModel}');
      final streamResult = await _visionLM!.generateCompletionStream(
        messages: [
          ChatMessage(
            content: _deafBlindPrompt,
            role: 'user',
            images: [tempPath],
          ),
        ],
        params: CactusCompletionParams(maxTokens: VisionConfig.visionMaxTokens),
      );

      // Stream chunks to UI immediately as they arrive
      final buffer = StringBuffer();
      int chunkCount = 0;
      
      debugPrint('📡 Starting stream...');
      await for (final chunk in streamResult.stream) {
        chunkCount++;
        buffer.write(chunk);
        // Send each chunk immediately to UI for live streaming
        onStreamChunk?.call(buffer.toString(), false);
        
        // Debug first few chunks
        if (chunkCount <= 3) {
          debugPrint('📦 Chunk $chunkCount: "$chunk"');
        }
      }

      final result = await streamResult.result;
      final rawResponse = buffer.toString();
      
      final elapsed = DateTime.now().difference(startTime).inMilliseconds;
      debugPrint('✅ Vision complete: $elapsed ms, ${result.tokensPerSecond.toStringAsFixed(0)} tok/s, $chunkCount chunks');
      debugPrint('📝 RAW Response: $rawResponse');
      
      final cleanedResponse = _cleanResponse(rawResponse);
      debugPrint('🧹 Cleaned Response: $cleanedResponse');

      // Parse danger and objects
      final dangerInfo = DangerDetector.analyzeScene(cleanedResponse);
      final objects = _extractObjects(cleanedResponse);
      final morsePattern = _generateMorseForContext(dangerInfo, objects);

      // Notify completion with final response
      onStreamChunk?.call(cleanedResponse, true);

      // Use tool LLM if enabled (skip for fast mode)
      if (!VisionConfig.useFastMode && _isToolLMInitialized && _toolLM != null) {
        final toolResult = await _processWithToolLLM(
          cleanedResponse,
          dangerInfo,
          objects,
          morsePattern,
          result.tokensPerSecond,
          result.timeToFirstTokenMs.toInt(),
        );
        return toolResult;
      }

      return VisionAnalysisResult(
        response: cleanedResponse,
        toolCalls: const [],
        success: true,
        parsedDangerInfo: dangerInfo,
        detectedObjects: objects,
        tokensPerSecond: result.tokensPerSecond,
        timeToFirstTokenMs: result.timeToFirstTokenMs.toInt(),
        morsePattern: morsePattern,
      );
    } catch (e) {
      debugPrint('❌ Analysis error: $e');
      if (e is VisionException) rethrow;
      throw VisionException(message: 'Analysis failed: $e');
    } finally {
      _isCurrentlyAnalyzing = false;
      // Async cleanup
      _cleanupFile(tempPath);
    }
  }

  /// Process with Tool LLM using STREAMING for fast response
  Future<VisionAnalysisResult> _processWithToolLLM(
    String description,
    DangerInfo dangerInfo,
    List<String> objects,
    String morsePattern,
    double tokensPerSecond,
    int timeToFirstTokenMs,
  ) async {
    try {
      debugPrint('Tool LLM streaming: $description');
      
      // Use streaming for tool LLM as well
      final streamResult = await _toolLM!.generateCompletionStream(
        messages: [
          ChatMessage(
            content: 'Scene: "$description". Call tools: detect_danger if hazard, speak_text with short message, vibrate_morse for main object.',
            role: 'user',
          ),
        ],
        params: CactusCompletionParams(
          maxTokens: VisionConfig.toolMaxTokens,
          tools: AstraTools.allTools,
        ),
      );

      // Stream through response
      await for (final _ in streamResult.stream) {
        // Just consume stream for speed
      }
      
      final toolResult = await streamResult.result;
      debugPrint('Tool calls: ${toolResult.toolCalls.length}');

      // Extract info from tool calls
      DangerInfo? toolDangerInfo;
      String toolMorse = morsePattern;
      
      for (final call in toolResult.toolCalls) {
        debugPrint('Tool: ${call.name} -> ${call.arguments}');
        
        if (call.name == 'detect_danger' || call.name == 'alert_danger') {
          toolDangerInfo = _parseDangerFromToolCall(call);
        }
        if (call.name == 'vibrate_morse') {
          toolMorse = _getMorseForObject(call.arguments['object_type'] ?? '');
        }
      }

      return VisionAnalysisResult(
        response: description,
        toolCalls: toolResult.toolCalls,
        success: true,
        parsedDangerInfo: toolDangerInfo ?? dangerInfo,
        detectedObjects: objects,
        tokensPerSecond: tokensPerSecond,
        timeToFirstTokenMs: timeToFirstTokenMs,
        morsePattern: toolMorse,
      );
    } catch (e) {
      debugPrint('Tool error: $e');
      return VisionAnalysisResult(
        response: description,
        toolCalls: const [],
        success: true,
        parsedDangerInfo: dangerInfo,
        detectedObjects: objects,
        tokensPerSecond: tokensPerSecond,
        timeToFirstTokenMs: timeToFirstTokenMs,
        morsePattern: morsePattern,
      );
    }
  }

  /// Parse danger info from tool call
  DangerInfo _parseDangerFromToolCall(ToolCall call) {
    final args = call.arguments;
    final type = _parseDangerType(args['danger_type'] ?? args['alert_type']);
    final level = _parseDangerLevel(args['danger_level'] ?? 'warning');
    final desc = args['description'] ?? args['message'] ?? '';
    
    return DangerInfo(
      type: type,
      level: level,
      description: desc,
      morsePattern: _getMorsePattern(type, level),
    );
  }

  /// Generate morse pattern based on context
  String _generateMorseForContext(DangerInfo dangerInfo, List<String> objects) {
    // Priority 1: Danger alerts
    if (dangerInfo.level == DangerLevel.critical) {
      return MorseCode.danger; // SOS-like pattern
    }
    if (dangerInfo.level == DangerLevel.danger) {
      return _getMorseForDangerType(dangerInfo.type);
    }
    
    // Priority 2: First detected object
    if (objects.isNotEmpty) {
      return _getMorseForObject(objects.first);
    }
    
    // Default: Safe signal
    return MorseCode.safe;
  }

  /// Get morse for danger type
  String _getMorseForDangerType(DangerType type) {
    return switch (type) {
      DangerType.vehicle => MorseCode.vehicle,
      DangerType.water => MorseCode.water,
      DangerType.road => MorseCode.road,
      DangerType.obstacle => MorseCode.obstacle,
      DangerType.general => MorseCode.danger,
      DangerType.none => MorseCode.safe,
    };
  }

  /// Get morse for object type
  String _getMorseForObject(String object) {
    final lower = object.toLowerCase();
    if (lower.contains('person') || lower.contains('people')) {
      return MorseCode.person;
    }
    if (lower.contains('car') || lower.contains('vehicle') || lower.contains('truck')) {
      return MorseCode.vehicle;
    }
    if (lower.contains('water') || lower.contains('pool')) {
      return MorseCode.water;
    }
    if (lower.contains('road') || lower.contains('street')) {
      return MorseCode.road;
    }
    if (lower.contains('stairs') || lower.contains('wall') || lower.contains('obstacle')) {
      return MorseCode.obstacle;
    }
    return MorseCode.safe;
  }

  /// Get morse pattern for danger type and level
  String _getMorsePattern(DangerType type, DangerLevel level) {
    if (level == DangerLevel.critical || level == DangerLevel.danger) {
      return MorseCode.danger;
    }
    return _getMorseForDangerType(type);
  }

  DangerType _parseDangerType(String? type) {
    final t = type?.toLowerCase() ?? '';
    if (t.contains('vehicle') || t.contains('car') || t.contains('moving')) {
      return DangerType.vehicle;
    }
    if (t.contains('water') || t.contains('pool')) {
      return DangerType.water;
    }
    if (t.contains('road') || t.contains('street') || t.contains('crossing')) {
      return DangerType.road;
    }
    if (t.contains('obstacle') || t.contains('stairs') || t.contains('hole')) {
      return DangerType.obstacle;
    }
    return DangerType.general;
  }

  DangerLevel _parseDangerLevel(String? level) {
    final l = level?.toLowerCase() ?? '';
    if (l.contains('critical')) return DangerLevel.critical;
    if (l.contains('danger')) return DangerLevel.danger;
    if (l.contains('warning')) return DangerLevel.warning;
    if (l.contains('caution')) return DangerLevel.caution;
    return DangerLevel.safe;
  }

  /// Clean response - prepare for TTS output
  /// Aggressively removes ALL formatting, special characters, code blocks
  /// Output should be plain text only - suitable for speech
  String _cleanResponse(String response) {
    String cleaned = response;
    
    // STEP 1: Remove all code blocks (```...```)
    cleaned = cleaned.replaceAll(RegExp(r'```[\s\S]*?```'), '');
    cleaned = cleaned.replaceAll(RegExp(r'`[^`]+`'), ''); // inline code
    
    // STEP 2: Remove all special tokens and tags
    cleaned = cleaned
        .replaceAll('<|im_end|>', '')
        .replaceAll('<|endoftext|>', '')
        .replaceAll('<|end|>', '')
        .replaceAll('</s>', '')
        .replaceAll(RegExp(r'<think>.*?</think>', dotAll: true), '')
        .replaceAll(RegExp(r'<[^>]+>'), ''); // All HTML/XML tags
    
    // STEP 3: Remove markdown formatting
    cleaned = cleaned
        .replaceAll(RegExp(r'\*\*([^*]+)\*\*'), r'$1') // **bold**
        .replaceAll(RegExp(r'\*([^*]+)\*'), r'$1')     // *italic*
        .replaceAll(RegExp(r'__([^_]+)__'), r'$1')     // __bold__
        .replaceAll(RegExp(r'_([^_]+)_'), r'$1')       // _italic_
        .replaceAll(RegExp(r'#{1,6}\s*'), '')          // # headers
        .replaceAll('###', '')
        .replaceAll('---', '')
        .replaceAll('***', '');
    
    // STEP 4: Remove bullet points, numbered lists, labels
    cleaned = cleaned
        .replaceAll(RegExp(r'^\s*[-*•]\s*', multiLine: true), '')
        .replaceAll(RegExp(r'^\s*\d+\.\s*', multiLine: true), '')
        .replaceAll(RegExp(r'^[A-Z][A-Z\s]+:', multiLine: true), '') // LABELS:
        .replaceAll(RegExp(r'\*\*[^*]+\*\*:\s*', multiLine: true), ''); // **Label**:
    
    // STEP 5: Remove special characters that TTS can't handle
    cleaned = cleaned
        .replaceAll(RegExp(r'[*_#`~|\\/<>{}[\]()=+]'), ' ')
        .replaceAll(RegExp(r'[:;](?=\s|$)'), '.')  // Replace : and ; at end with .
        .replaceAll(':', ' ')
        .replaceAll(';', '.');
    
    // STEP 6: Remove common AI prefixes
    cleaned = cleaned
        .replaceAll(RegExp(r'^(Sure!?|Here is|Okay|Of course)[^.]*\.?\s*', caseSensitive: false), '')
        .replaceAll(RegExp(r'^(Step-by-step|Let me|I will)[^.]*\.?\s*', caseSensitive: false), '')
        .replaceAll(RegExp(r'^(Based on|Looking at|Analyzing)[^.]*\.?\s*', caseSensitive: false), '');
    
    // STEP 7: Clean whitespace and newlines
    cleaned = cleaned
        .replaceAll(RegExp(r'[\n\r]+'), ' ')  // All newlines to space
        .replaceAll(RegExp(r'\s+'), ' ')       // Multiple spaces to one
        .trim();
    
    // STEP 8: Fix punctuation
    cleaned = cleaned
        .replaceAll(RegExp(r'\.+'), '.')       // Multiple dots to one
        .replaceAll(RegExp(r'\s+\.'), '.')     // Space before dot
        .replaceAll(RegExp(r'\.\s*\.'), '.')   // Double dots
        .replaceAll(RegExp(r'\s+,'), ',')      // Space before comma
        .trim();
    
    // STEP 9: Ensure proper sentence ending
    if (cleaned.isNotEmpty && !cleaned.endsWith('.') && !cleaned.endsWith('!') && !cleaned.endsWith('?')) {
      cleaned = '$cleaned.';
    }
    
    // STEP 10: Limit to ~2 sentences (around 200 chars for TTS)
    if (cleaned.length > 250) {
      // Find second sentence end
      int firstPeriod = cleaned.indexOf('.');
      if (firstPeriod > 0 && firstPeriod < cleaned.length - 1) {
        int secondPeriod = cleaned.indexOf('.', firstPeriod + 1);
        if (secondPeriod > 0 && secondPeriod < 250) {
          cleaned = cleaned.substring(0, secondPeriod + 1);
        } else if (firstPeriod < 200) {
          // Just take first sentence if it's reasonable length
          cleaned = cleaned.substring(0, firstPeriod + 1);
        } else {
          // Truncate at word boundary
          final lastSpace = cleaned.lastIndexOf(' ', 200);
          if (lastSpace > 50) {
            cleaned = '${cleaned.substring(0, lastSpace)}.';
          }
        }
      }
    }
    
    // STEP 11: Final cleanup
    cleaned = cleaned.trim();
    
    // STEP 12: Provide default if empty or too short
    if (cleaned.isEmpty || cleaned.length < 15) {
      cleaned = 'I can see an area in front of you. Please try again for a clearer image.';
    }
    
    debugPrint('🧹 Cleaned for TTS (${cleaned.length} chars): "$cleaned"');
    return cleaned;
  }

  /// Extract objects from description
  List<String> _extractObjects(String description) {
    const objects = [
      'person', 'people', 'car', 'vehicle', 'truck', 'bus', 'motorcycle',
      'bicycle', 'tree', 'building', 'door', 'chair', 'table', 'road',
      'sidewalk', 'stairs', 'steps', 'water', 'wall', 'floor', 'window',
      'sign', 'pole', 'fence', 'traffic light', 'dog', 'cat', 'animal',
    ];
    final lower = description.toLowerCase();
    return objects.where((o) => lower.contains(o)).toList();
  }

  /// Async file cleanup
  void _cleanupFile(String path) {
    Future.microtask(() async {
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    });
  }

  /// Legacy method
  Future<String> analyzeImage(Uint8List imageBytes) async {
    final result = await analyzeImageWithTools(imageBytes);
    return result.response;
  }

  /// Unload models
  void unloadModel() {
    try {
      if (_visionLM != null && _isVisionInitialized) {
        _visionLM!.unload();
        debugPrint('Vision unloaded');
      }
      if (_toolLM != null && _isToolLMInitialized) {
        _toolLM!.unload();
        debugPrint('Tool LLM unloaded');
      }
    } catch (e) {
      debugPrint('Unload error: $e');
    }
    _isVisionInitialized = false;
    _isToolLMInitialized = false;
  }

  /// Dispose service
  void dispose() {
    unloadModel();
    _visionLM = null;
    _toolLM = null;
    _tempFilePath = null;
  }

  /// Check if models downloaded
  Future<bool> isModelDownloaded() async {
    try {
      final lm = _visionLM ?? CactusLM();
      final models = await lm.getModels();
      
      final vision = models.where((m) => m.slug == VisionConfig.visionModel);
      final visionOk = vision.isNotEmpty && vision.first.isDownloaded;
      
      if (VisionConfig.useFastMode) return visionOk;
      
      final tool = models.where((m) => m.slug == VisionConfig.toolCallingModel);
      final toolOk = tool.isNotEmpty && tool.first.isDownloaded;
      
      return visionOk && toolOk;
    } catch (e) {
      return false;
    }
  }
}
