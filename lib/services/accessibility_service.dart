import 'package:flutter_accessibility_service/flutter_accessibility_service.dart';
import 'package:flutter_accessibility_service/accessibility_event.dart';
import 'package:flutter_accessibility_service/constants.dart';
import '../utils/logger.dart';

class AccessibilityServiceManager {
  /// Проверить включён ли Accessibility Service
  static Future<bool> isEnabled() async {
    try {
      return await FlutterAccessibilityService.isAccessibilityPermissionEnabled();
    } catch (e) {
      AppLogger.error('Failed to check accessibility', e);
      return false;
    }
  }

  /// Запросить разрешение
  static Future<void> requestPermission() async {
    try {
      await FlutterAccessibilityService.requestAccessibilityPermission();
    } catch (e) {
      AppLogger.error('Failed to request accessibility', e);
    }
  }

  /// Поток событий доступности
  static Stream<AccessibilityEvent> get eventStream =>
      FlutterAccessibilityService.accessStream;

  /// Выполнить действие над узлом
  static Future<bool> performNodeAction(NodeAction action, AccessibilityEvent event) async {
    try {
      return await FlutterAccessibilityService.performAction(event, action);
    } catch (e) {
      AppLogger.error('Failed to perform accessibility action', e);
      return false;
    }
  }

  /// Глобальное действие (назад, домой, уведомления и т.д.)
  static Future<bool> performGlobalAction(GlobalAction action) async {
    try {
      return await FlutterAccessibilityService.performGlobalAction(action);
    } catch (e) {
      AppLogger.error('Failed to perform global action', e);
      return false;
    }
  }

  /// Найти текст на экране и кликнуть по нему
  static Future<bool> clickText(String text) async {
    try {
      final events = await FlutterAccessibilityService.getRoot();
      if (events == null) return false;

      final result = _findNodeByText(events, text);
      if (result != null) {
        await FlutterAccessibilityService.performAction(result, NodeAction.click);
        return true;
      }
      return false;
    } catch (e) {
      AppLogger.error('clickText failed', e);
      return false;
    }
  }

  /// Найти узел по тексту (рекурсивно)
  static AccessibilityEvent? _findNodeByText(AccessibilityEvent node, String text) {
    final nodeText = node.text?.toLowerCase() ?? '';
    final contentDesc = node.contentDescription?.toLowerCase() ?? '';

    if (nodeText.contains(text.toLowerCase()) || contentDesc.contains(text.toLowerCase())) {
      return node;
    }

    if (node.children != null) {
      for (final child in node.children!) {
        final found = _findNodeByText(child, text);
        if (found != null) return found;
      }
    }

    return null;
  }

  /// Получить корневой узел экрана
  static Future<AccessibilityEvent?> getRoot() async {
    try {
      return await FlutterAccessibilityService.getRoot();
    } catch (e) {
      AppLogger.error('getRoot failed', e);
      return null;
    }
  }

  /// Получить весь текст на экране
  static Future<String> getScreenText() async {
    try {
      final root = await FlutterAccessibilityService.getRoot();
      if (root == null) return '';
      final texts = <String>[];
      _collectText(root, texts);
      return texts.join('\n');
    } catch (e) {
      AppLogger.error('getScreenText failed', e);
      return '';
    }
  }

  static void _collectText(AccessibilityEvent node, List<String> texts) {
    if (node.text != null && node.text!.isNotEmpty) {
      texts.add(node.text!);
    }
    if (node.contentDescription != null && node.contentDescription!.isNotEmpty) {
      texts.add(node.contentDescription!);
    }
    if (node.children != null) {
      for (final child in node.children!) {
        _collectText(child, texts);
      }
    }
  }

  static Future<List<GlobalAction>> getSystemActions() async {
    try {
      return await FlutterAccessibilityService.getSystemActions();
    } catch (e) {
      AppLogger.error('Failed to get system actions', e);
      return [];
    }
  }
}
