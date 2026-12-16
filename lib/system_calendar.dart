import 'package:device_calendar/device_calendar.dart';
import 'package:flutter/foundation.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// 新增行程到系統行事曆的結果
class SystemCalendarResult {
  final bool success;
  final String message;

  const SystemCalendarResult(this.success, this.message);
}

/// 查詢系統行事曆的結果
class SystemCalendarEvents {
  final List<Map<String, String>> events;

  /// true 表示確實從系統行事曆取得（可能為空清單）
  final bool fromSystem;
  final String? note;

  const SystemCalendarEvents(
    this.events, {
    required this.fromSystem,
    this.note,
  });
}

/// 封裝 device_calendar 套件，處理權限、挑選可寫入的行事曆與時區
class SystemCalendarService {
  static final DeviceCalendarPlugin _plugin = DeviceCalendarPlugin();
  static bool _tzReady = false;

  /// 系統行事曆僅支援 Android 與 iOS，網頁版不支援
  static bool get isSupported {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  static void _ensureTimeZones() {
    if (_tzReady) return;
    tzdata.initializeTimeZones();
    _tzReady = true;
  }

  /// 確保已取得行事曆權限；失敗時回傳錯誤原因
  static Future<String?> _ensurePermission() async {
    if (!isSupported) return '系統行事曆僅支援 Android / iOS 裝置';
    try {
      final has = await _plugin.hasPermissions();
      if (has.data == true) return null;
      final res = await _plugin.requestPermissions();
      if (res.isSuccess || res.data == true) return null;
      if (res.errors.isNotEmpty) {
        return '未取得行事曆權限（${res.errors.first.errorMessage}）';
      }
      return '未取得行事曆權限';
    } catch (e) {
      return '呼叫系統行事曆失敗：$e';
    }
  }

  /// 挑選可寫入的行事曆：優先系統預設，其次任何非唯讀行事曆
  static Calendar? _pickWritable(List<Calendar> calendars) {
    Calendar? fallback;
    for (final c in calendars) {
      if (c.id == null || c.id!.isEmpty) continue;
      if (c.isReadOnly == true) continue;
      if (c.isDefault == true) return c;
      fallback ??= c;
    }
    return fallback;
  }

  /// 新增行程到系統行事曆
  static Future<SystemCalendarResult> addEvent({
    required String title,
    required DateTime start,
    String? description,
  }) async {
    final permissionError = await _ensurePermission();
    if (permissionError != null) {
      return SystemCalendarResult(false, permissionError);
    }

    try {
      _ensureTimeZones();
      final calendarsRes = await _plugin.retrieveCalendars();
      final calendars = calendarsRes.data ?? const <Calendar>[];
      final target = _pickWritable(calendars);
      if (target == null) {
        return const SystemCalendarResult(false, '找不到可寫入的行事曆帳號');
      }

      final event = Event(
        target.id,
        title: title,
        description: description,
        start: tz.TZDateTime.from(start, tz.local),
        end: tz.TZDateTime.from(start.add(const Duration(hours: 1)), tz.local),
      );

      final res = await _plugin.createOrUpdateEvent(event);
      if (res != null && res.isSuccess) {
        return SystemCalendarResult(true, '已同步至系統行事曆（${target.name ?? '行事曆'}）');
      }
      final msg = res?.errors.isNotEmpty == true
          ? res!.errors.first.errorMessage
          : '寫入失敗';
      return SystemCalendarResult(false, msg);
    } catch (e) {
      return SystemCalendarResult(false, '寫入系統行事曆失敗：$e');
    }
  }

  /// 查詢指定日期（當地時間整天）的系統行事曆行程
  static Future<SystemCalendarEvents> eventsOn(DateTime day) async {
    final permissionError = await _ensurePermission();
    if (permissionError != null) {
      return SystemCalendarEvents(
        const [],
        fromSystem: false,
        note: permissionError,
      );
    }

    try {
      _ensureTimeZones();
      final calendarsRes = await _plugin.retrieveCalendars();
      final calendars = calendarsRes.data ?? const <Calendar>[];
      final start = DateTime(day.year, day.month, day.day);
      final end = start.add(const Duration(days: 1));

      final collected = <Map<String, String>>[];
      final seen = <String>{};

      for (final c in calendars) {
        if (c.id == null || c.id!.isEmpty) continue;
        final res = await _plugin.retrieveEvents(
          c.id,
          RetrieveEventsParams(startDate: start, endDate: end),
        );
        if (!res.isSuccess || res.data == null) continue;
        for (final e in res.data!) {
          final title = (e.title ?? '').trim();
          if (title.isEmpty) continue;
          final isAllDay = e.allDay == true;
          // 套件回傳的時間帶有行程自己的時區，需換算成裝置當地時間
          final rawStart = e.start;
          final startTime = rawStart == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(
                  rawStart.millisecondsSinceEpoch,
                );
          final timeLabel = isAllDay
              ? '全天'
              : (startTime == null
                    ? '-'
                    : '${startTime.hour.toString().padLeft(2, '0')}:'
                          '${startTime.minute.toString().padLeft(2, '0')}');
          final key =
              '${e.eventId ?? ''}|$title|${startTime?.millisecondsSinceEpoch ?? 0}';
          if (!seen.add(key)) continue;
          collected.add({
            'title': title,
            'time': timeLabel,
            'calendar': c.name ?? '',
            '_sort': (isAllDay ? -1 : (startTime?.millisecondsSinceEpoch ?? 0))
                .toString(),
          });
        }
      }

      collected.sort(
        (a, b) => int.parse(a['_sort']!).compareTo(int.parse(b['_sort']!)),
      );
      for (final item in collected) {
        item.remove('_sort');
      }

      return SystemCalendarEvents(collected, fromSystem: true);
    } catch (e) {
      return SystemCalendarEvents(
        const [],
        fromSystem: false,
        note: '讀取系統行事曆失敗：$e',
      );
    }
  }
}
