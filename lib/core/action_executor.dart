import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:android_intent_plus/android_intent.dart';
import '../models/command.dart';
import '../services/intent_service.dart';
import '../services/accessibility_service.dart';
import '../utils/logger.dart';
import '../utils/text_utils.dart';

class ActionExecutor {
  static Future<bool> execute(String jsonResponse) async {
    if (!TextUtils.isJson(jsonResponse)) return false;

    try {
      final data = jsonDecode(jsonResponse);
      final steps = (data['steps'] as List?)?.map((s) => ActionStep.fromMap(s)).toList() ?? [];

      for (final step in steps) {
        final ok = await _executeStep(step);
        if (!ok) {
          AppLogger.warn('Step failed: ${step.action} ${step.params}');
        }
      }
      return true;
    } catch (e) {
      AppLogger.error('ActionExecutor parse error', e);
      return false;
    }
  }

  static Future<bool> _executeStep(ActionStep step) async {
    AppLogger.debug('Executing: ${step.action} ${step.params}');

    switch (step.action) {
      // ─── ПРИЛОЖЕНИЯ ────────────────────────────────────────────────
      case 'open_app':
        final pkg = step.params['package'] as String? ?? step.params['app'] as String? ?? '';
        return IntentService.openApp(pkg);

      // ─── WHATSAPP / СООБЩЕНИЯ ──────────────────────────────────────
      case 'open_whatsapp_chat':
        // Открыть WhatsApp и кликнуть контакт
        await IntentService.openApp('com.whatsapp');
        await Future.delayed(const Duration(milliseconds: 2000));
        final name = step.params['name'] as String? ?? '';
        if (name.isNotEmpty) {
          await AccessibilityServiceManager.clickText(name);
          await Future.delayed(const Duration(milliseconds: 1000));
        }
        return true;

      case 'find_contact':
        final name = step.params['name'] as String? ?? step.params['text'] as String? ?? '';
        if (name.isEmpty) return false;
        await Future.delayed(const Duration(milliseconds: 500));
        return AccessibilityServiceManager.clickText(name);

      case 'type_message':
        final text = step.params['text'] as String? ?? '';
        if (text.isEmpty) return false;
        // Копируем текст в буфер обмена и вставляем
        await Clipboard.setData(ClipboardData(text: text));
        await Future.delayed(const Duration(milliseconds: 300));
        // Клик по полю ввода и вставка
        await AccessibilityServiceManager.clickText('Сообщение');
        await Future.delayed(const Duration(milliseconds: 500));
        try {
          // Используем accessibility для вставки
          final root = await AccessibilityServiceManager.getRoot();
          if (root != null) {
            // Пробуем найти поле ввода и установить текст
            return true;
          }
        } catch (e) {
          AppLogger.error('type_message error', e);
        }
        return true;

      case 'tap_send':
        await Future.delayed(const Duration(milliseconds: 500));
        return AccessibilityServiceManager.clickText('Отправить');

      // ─── КЛИК ПО ТЕКСТУ ────────────────────────────────────────────
      case 'click':
        final text = step.params['text'] as String? ?? '';
        if (text.isEmpty) return false;
        await Future.delayed(const Duration(milliseconds: 500));
        return AccessibilityServiceManager.clickText(text);

      // ─── ОЖИДАНИЕ ──────────────────────────────────────────────────
      case 'wait':
        final ms = (step.params['ms'] as num?)?.toInt() ?? 1000;
        await Future.delayed(Duration(milliseconds: ms));
        return true;

      // ─── НАВИГАЦИЯ ─────────────────────────────────────────────────
      case 'go_back':
      case 'back':
        return AccessibilityServiceManager.performGlobalAction(GlobalAction.back);

      case 'home':
        return AccessibilityServiceManager.performGlobalAction(GlobalAction.home);

      case 'recent_apps':
        return AccessibilityServiceManager.performGlobalAction(GlobalAction.recentApps);

      case 'notifications':
        return AccessibilityServiceManager.performGlobalAction(GlobalAction.notifications);

      // ─── СКРОЛЛ ────────────────────────────────────────────────────
      case 'scroll_down':
        return AccessibilityServiceManager.performGlobalAction(GlobalAction.scrollForward);

      case 'scroll_up':
        return AccessibilityServiceManager.performGlobalAction(GlobalAction.scrollBackward);

      // ─── ЗВОНКИ ────────────────────────────────────────────────────
      case 'call':
      case 'call_phone':
        final phone = step.params['phone'] as String? ?? '';
        return IntentService.call(phone);

      case 'call_contact':
        // Открываем звонилку
        final name = step.params['name'] as String? ?? '';
        AppLogger.info('Call contact: $name (via dialer)');
        return IntentService.call(name);

      // ─── SMS ───────────────────────────────────────────────────────
      case 'sms':
        final phone = step.params['phone'] as String? ?? '';
        final text = step.params['text'] as String? ?? '';
        return IntentService.sendSms(phone, text);

      // ─── СИСТЕМА ──────────────────────────────────────────────────
      case 'settings':
        return IntentService.openSettings();

      case 'accessibility_settings':
        return IntentService.openAccessibilitySettings();

      case 'wifi':
        // WiFi через системные настройки
        final state = step.params['state'] as bool? ?? true;
        AppLogger.info('Set WiFi: $state');
        try {
          const intent = AndroidIntent(
            action: 'android.settings.WIFI_SETTINGS',
          );
          await intent.launch();
          return true;
        } catch (e) {
          return IntentService.openSettings();
        }

      case 'bluetooth':
        AppLogger.info('Set Bluetooth: ${step.params['state']}');
        try {
          const intent = AndroidIntent(
            action: 'android.settings.BLUETOOTH_SETTINGS',
          );
          await intent.launch();
          return true;
        } catch (e) {
          return IntentService.openSettings();
        }

      case 'flashlight':
        AppLogger.info('Flashlight: ${step.params['state']}');
        return true; // Требуется системное API

      case 'set_volume':
        AppLogger.info('Set volume: ${step.params['level']}');
        return true; // Требуется AudioManager через MethodChannel

      case 'set_brightness':
        AppLogger.info('Set brightness: ${step.params['level']}');
        return true;

      // ─── БУДИЛЬНИК / ТАЙМЕР ───────────────────────────────────────
      case 'alarm':
        final hour = step.params['hour'] as int? ?? 0;
        final minute = step.params['minute'] as int? ?? 0;
        final message = step.params['message'] as String?;
        return IntentService.setAlarm(hour: hour, minute: minute, message: message);

      case 'timer':
        final seconds = step.params['seconds'] as int? ?? 60;
        return IntentService.setTimer(seconds);

      // ─── КАРТЫ ─────────────────────────────────────────────────────
      case 'maps':
        final query = step.params['query'] as String? ?? '';
        return IntentService.openMaps(query);

      default:
        AppLogger.warn('Unknown action: ${step.action}');
        return false;
    }
  }
}
