import 'dart:io';

import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

/// Trình phát âm thanh offline cho bài học: ưu tiên file mp3 cục bộ (`just_audio`),
/// dự phòng đọc tiếng Anh offline qua Android `TextToSpeech` (`vn.kidguard/tts`) khi thiếu file
/// hoặc lỗi phát mp3.
abstract interface class LessonAudioPlayer {
  Future<void> playItem({
    required String? localAudioPath,
    required String fallbackEnglishText,
  });

  Future<void> stop();

  Future<void> dispose();
}

/// Giao diện tối giản cho bộ đọc TTS dự phòng để dễ kiểm thử.
abstract interface class OfflineTtsSpeaker {
  Future<void> speak(String text, {String language = 'en-US'});

  Future<void> stop();
}

/// Cầu nối tới `OfflineTtsHandler.kt` (`android.speech.tts.TextToSpeech` offline).
class ChannelOfflineTtsSpeaker implements OfflineTtsSpeaker {
  const ChannelOfflineTtsSpeaker();

  static const channelName = 'vn.kidguard/tts';
  static const _channel = MethodChannel(channelName);

  @override
  Future<void> speak(String text, {String language = 'en-US'}) async {
    await _channel.invokeMethod<bool>('speak', {
      'text': text,
      'language': language,
      'speechRate': 0.85,
    });
  }

  @override
  Future<void> stop() async {
    await _channel.invokeMethod<bool>('stop');
  }
}

class DefaultLessonAudioPlayer implements LessonAudioPlayer {
  DefaultLessonAudioPlayer({
    AudioPlayer? audioPlayer,
    OfflineTtsSpeaker? ttsSpeaker,
  }) : _audioPlayer = audioPlayer,
       _ttsSpeaker = ttsSpeaker ?? const ChannelOfflineTtsSpeaker();

  AudioPlayer? _audioPlayer;
  final OfflineTtsSpeaker _ttsSpeaker;
  bool _disposed = false;

  @override
  Future<void> playItem({
    required String? localAudioPath,
    required String fallbackEnglishText,
  }) async {
    if (_disposed) return;
    await stop();

    if (localAudioPath != null && localAudioPath.isNotEmpty) {
      final file = File(localAudioPath);
      if (await file.exists() && await file.length() > 0) {
        try {
          final player = _audioPlayer ??= AudioPlayer();
          await player.setFilePath(localAudioPath);
          await player.play();
          return;
        } catch (_) {
          // Chuyển sang TTS dự phòng bên dưới nếu thiết bị không phát được mp3.
        }
      }
    }

    await _speakFallback(fallbackEnglishText);
  }

  Future<void> _speakFallback(String text) async {
    if (_disposed || text.trim().isEmpty) return;
    try {
      await _ttsSpeaker.speak(text);
    } catch (_) {
      // Bỏ qua an toàn nếu máy không cài bộ tổng hợp giọng nói offline.
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _audioPlayer?.stop();
    } catch (_) {
      // Bỏ qua lỗi khi dừng trình phát mp3.
    }
    try {
      await _ttsSpeaker.stop();
    } catch (_) {
      // Bỏ qua lỗi khi dừng TTS dự phòng.
    }
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    try {
      await _audioPlayer?.dispose();
    } catch (_) {
      // Bỏ qua lỗi khi giải phóng trình phát mp3.
    }
    try {
      await _ttsSpeaker.stop();
    } catch (_) {
      // Bỏ qua lỗi khi dừng TTS lúc đóng màn hình.
    }
  }
}
