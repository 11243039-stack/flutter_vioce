import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:speech_to_text_platform_interface/speech_to_text_platform_interface.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';

import 'api_services.dart';
import 'system_calendar.dart';
import 'web_recorder_stub.dart'
    if (dart.library.js_interop) 'web_recorder_web.dart';

/// 由 CI 以 --dart-define=BUILD_TAG=<commit> 帶入，用來確認手機上跑的是哪一版
const String kBuildTag = String.fromEnvironment('BUILD_TAG', defaultValue: 'dev');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await ApiServices.loadKeys();
  } catch (e) {
    debugPrint('讀取 API 設定失敗: $e');
  }
  runApp(const VoiceAssistantApp());
}

class VoiceAssistantApp extends StatelessWidget {
  const VoiceAssistantApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CS 智慧語音助理',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF2563EB),
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF3B82F6),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const HomeScreen(),
    );
  }
}

// ==========================================
// 1. 資料模型 (Data Models)
// ==========================================

enum MessageSender { user, assistant }

enum CardType { none, travel, restaurant, calendar, weather, exchange }

class ChatMessage {
  final String text;
  final MessageSender sender;
  final DateTime timestamp;
  final CardType cardType;
  final List<Map<String, String>>? recommendations;

  ChatMessage({
    required this.text,
    required this.sender,
    required this.timestamp,
    this.cardType = CardType.none,
    this.recommendations,
  });
}

class CalendarEvent {
  final String id;
  final String title;
  final String timeLabel;
  final DateTime createdAt;

  CalendarEvent({
    required this.id,
    required this.title,
    required this.timeLabel,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'timeLabel': timeLabel,
    'createdAt': createdAt.toIso8601String(),
  };

  factory CalendarEvent.fromJson(Map<String, dynamic> json) => CalendarEvent(
    id: json['id'],
    title: json['title'],
    timeLabel: json['timeLabel'],
    createdAt: DateTime.parse(json['createdAt']),
  );
}

// ==========================================
// 2. 意圖解析與推薦資料庫 (NLU & Mock Database)
// ==========================================

enum IntentType {
  addCalendar,
  queryCalendar,
  recommendTravel,
  recommendRestaurant,
  weather,
  exchange,
  greeting,
  unknown,
}

class ParsedIntent {
  final IntentType type;
  final Map<String, String> entities;

  ParsedIntent(this.type, [this.entities = const {}]);
}

class AssistantEngine {
  // 模擬旅遊行程資料庫
  static final List<Map<String, String>> travelDatabase = [
    {
      'city': '花蓮',
      'title': '花蓮山海秘境二日遊',
      'duration': '2天1夜',
      'spots': '七星潭看日出 → 慶修院 → 鯉魚潭獨木舟 → 東大門夜市',
      'budget': '約 NT 3,500',
    },
    {
      'city': '台北',
      'title': '台北文青與夜景一日遊',
      'duration': '1天',
      'spots': '華山文創園區 → 大稻埕老街 → 象山步道看 101 夜景',
      'budget': '約 NT 1,500',
    },
    {
      'city': '台南',
      'title': '台南古蹟與美食慢活行',
      'duration': '2天1夜',
      'spots': '赤崁樓 → 安平古堡 → 漁光島夕陽 → 國華街小吃巡禮',
      'budget': '約 NT 3,000',
    },
    {
      'city': '宜蘭',
      'title': '宜蘭溫泉與自然森呼吸',
      'duration': '2天1夜',
      'spots': '抹茶山步道 → 礁溪溫泉泡湯 → 羅東夜市 → 幾米公園',
      'budget': '約 NT 3,200',
    },
  ];

  // 模擬餐廳資料庫
  static final List<Map<String, String>> restaurantDatabase = [
    {
      'category': '拉麵',
      'city': '台北',
      'name': '一蘭拉麵 / 隱家拉麵',
      'rating': '4.7 ★',
      'price': 'NT 250 - 350',
      'desc': '濃郁豚骨湯頭，可客製化麵條軟硬度，資工系宵夜首選。',
    },
    {
      'category': '火鍋',
      'city': '花蓮',
      'name': '山海鮮味小火鍋',
      'rating': '4.6 ★',
      'price': 'NT 300 - 500',
      'desc': '使用在地新鮮蔬菜與海鮮，湯頭清甜不膩。',
    },
    {
      'category': '咖啡廳',
      'city': '台北',
      'name': '程式人深夜咖啡館',
      'rating': '4.8 ★',
      'price': 'NT 150 - 250',
      'desc': '提供高速 Wi-Fi 與免費插座，適合寫 Flutter 程式碼。',
    },
    {
      'category': '小吃',
      'city': '台南',
      'name': '阿堂鹹粥 / 牛肉湯老店',
      'rating': '4.5 ★',
      'price': 'NT 120 - 200',
      'desc': '每日新鮮現宰溫體牛肉，湯頭鮮美甘甜。',
    },
    {
      'category': '燒肉',
      'city': '台中',
      'name': '屋馬燒肉 / 茶六燒肉堂',
      'rating': '4.8 ★',
      'price': 'NT 900 - 1,500',
      'desc': '頂級和牛與雞湯無限續喝，聚餐慶功必吃。',
    },
  ];

  static const _zhDigits = {
    '零': 0,
    '一': 1,
    '二': 2,
    '兩': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9,
  };

  /// 統一語音辨識結果的寫法：「下午三點」→「下午3點」、「下星期一」→「下週一」
  static String normalize(String input) {
    return input
        .trim()
        .replaceAll('臺', '台')
        .replaceAll('：', ':')
        .replaceAll(RegExp(r'下個?(?:星期|禮拜|周|週)天(?!氣)'), '下週日')
        .replaceAll(RegExp(r'下個?(?:星期|禮拜|周|週)'), '下週')
        .replaceAllMapped(
          RegExp(r'([零一二兩三四五六七八九十]+)(?=\s*(?:點|分|月|日))'),
          (m) => '${_zhNumber(m.group(1)!)}',
        );
  }

  /// 將 0～99 的中文數字轉成整數
  static int _zhNumber(String zh) {
    final ten = zh.indexOf('十');
    if (ten < 0) {
      return zh.split('').fold(0, (sum, c) => sum * 10 + _zhDigits[c]!);
    }
    final tens = ten == 0 ? 1 : _zhDigits[zh[ten - 1]] ?? 1;
    final ones = ten == zh.length - 1 ? 0 : _zhDigits[zh[ten + 1]] ?? 0;
    return tens * 10 + ones;
  }

  /// 輕量級規則式意圖解析器 (Rule-based NLU)
  static ParsedIntent parse(String input) {
    final text = normalize(input);

    // 1. 查詢行事曆（支援「幫我查明天的行程」等指定日期的說法）
    final hasQueryVerb =
        text.contains('查') ||
        text.contains('看') ||
        text.contains('有什麼') ||
        text.contains('有哪些') ||
        text.contains('列出');
    final hasCalendarNoun =
        text.contains('行事曆') ||
        text.contains('行程') ||
        text.contains('待辦') ||
        text.contains('安排');
    // 「明天有行程嗎」沒有查詢動詞，但提到日期時也視為查詢
    final asksAboutDay =
        RegExp(r'今天|明天|後天|下週|\d+月\d+日').hasMatch(text) &&
        !RegExp(r'提醒|新增|加入|記錄|預約|開會').hasMatch(text);
    final isTravel = RegExp(r'旅遊|推薦|景點|玩').hasMatch(text);
    // 「明天有什麼事」「明天要做什麼」「明天有開會嗎」這類問句，沒說「行程」也算查詢
    final hasDay = RegExp(r'今天|明天|後天|下週|\d+月\d+日').hasMatch(text);
    final isQuestion = RegExp(
      r'有什麼|有哪些|有沒有|要做什麼|做什麼|幹嘛|什麼事|忙不忙|有空|嗎|呢|\?|？',
    ).hasMatch(text);
    final hasAddVerb = RegExp(r'提醒|新增|加入|記錄|預約').hasMatch(text);
    final otherTopic = RegExp(
      r'天氣|下雨|溫度|氣溫|冷|熱|吃|餐|美食|匯率|換|日圓|美金|台幣',
    ).hasMatch(text);
    final asksDaySchedule = hasDay && isQuestion && !hasAddVerb && !otherTopic;
    if (!isTravel &&
        ((hasCalendarNoun && (hasQueryVerb || asksAboutDay)) ||
            asksDaySchedule)) {
      String dayLabel = '';
      for (final d in ['今天', '明天', '後天']) {
        if (text.contains(d)) {
          dayLabel = d;
          break;
        }
      }
      final nextWeek = RegExp(r'下週[一二三四五六日]?').firstMatch(text);
      if (nextWeek != null) dayLabel = nextWeek.group(0)!;
      if (dayLabel.isEmpty) {
        final md = RegExp(r'\d+月\d+日').firstMatch(text);
        if (md != null) dayLabel = md.group(0)!;
      }
      return ParsedIntent(IntentType.queryCalendar, {'day': dayLabel});
    }

    // 2. 新增行事曆
    if (text.contains('提醒') ||
        text.contains('行事曆') ||
        text.contains('記錄') ||
        text.contains('預約') ||
        text.contains('開會')) {
      String timeLabel = '未指定時間';
      // 允許空白與逗號（語音轉文字常輸出「明天，12 點開會」）
      final timeRegex = RegExp(
        r'(今天|明天|後天|下週[一二三四五六日]?|\d+\s*月\s*\d+\s*日)?[\s，,、]*(凌晨|早上|上午|中午|下午|傍晚|晚上)?[\s，,、]*(\d+\s*點(?:\s*半|\s*\d+\s*分?)?|\d+\s*:\s*\d+)?',
      );
      for (final match in timeRegex.allMatches(text)) {
        if (match.group(1) == null &&
            match.group(2) == null &&
            match.group(3) == null) {
          continue;
        }
        timeLabel = match
            .group(0)!
            .replaceAll(RegExp(r'^[\s，,、]+|[\s，,、]+$'), '');
        break;
      }

      String title = text
          .replaceAll(RegExp(r'(幫我|請|記錄|加入|新增|提醒我|行事曆)'), '')
          .replaceAll(timeLabel, '')
          .replaceAll(RegExp(r'^[\s，,、。！!]+|[\s，,、。！!]+$'), '')
          .trim();
      if (title.isEmpty) title = '一般待辦事項';

      return ParsedIntent(IntentType.addCalendar, {
        'title': title,
        'timeLabel': timeLabel,
      });
    }

    // 3. 推薦旅遊行程
    if (text.contains('旅遊') ||
        text.contains('去哪玩') ||
        text.contains('景點') ||
        text.contains('行程')) {
      String city = '';
      for (var c in ['花蓮', '台北', '台南', '宜蘭']) {
        if (text.contains(c)) city = c;
      }
      return ParsedIntent(IntentType.recommendTravel, {'city': city});
    }

    // 4. 推薦餐廳
    if (text.contains('餐廳') ||
        text.contains('美食') ||
        text.contains('吃什麼') ||
        text.contains('餓') ||
        text.contains('拉麵') ||
        text.contains('火鍋') ||
        text.contains('咖啡') ||
        text.contains('燒肉')) {
      String keyword = '';
      for (var k in ['拉麵', '火鍋', '咖啡', '小吃', '燒肉', '花蓮', '台北', '台南', '台中']) {
        if (text.contains(k)) keyword = k;
      }
      return ParsedIntent(IntentType.recommendRestaurant, {'keyword': keyword});
    }

    // 5. 天氣查詢
    if (text.contains('天氣') ||
        text.contains('下雨') ||
        text.contains('氣溫') ||
        text.contains('溫度') ||
        text.contains('冷不冷') ||
        text.contains('熱不熱') ||
        text.contains('紫外線')) {
      String city = '';
      var bestIndex = -1;
      for (final name in ApiServices.cityCoordinates.keys) {
        final idx = text.indexOf(name);
        if (idx >= 0 && (bestIndex < 0 || idx < bestIndex)) {
          bestIndex = idx;
          city = name;
        }
      }
      if (city.isEmpty) city = '台北';
      return ParsedIntent(IntentType.weather, {'city': city});
    }

    // 6. 匯率換算
    if (text.contains('匯率') ||
        text.contains('換算') ||
        text.contains('兌換') ||
        text.contains('換')) {
      final codes = _extractCurrencies(text);
      if (codes.isNotEmpty ||
          text.contains('匯率') ||
          text.contains('換算') ||
          text.contains('兌換')) {
        String from = codes.isNotEmpty ? codes[0] : 'USD';
        String to;
        if (codes.length >= 2) {
          to = codes[1];
        } else {
          to = from == 'TWD' ? 'USD' : 'TWD';
        }

        double amount = 1;
        final amountMatch = RegExp(r'(\d+(?:\.\d+)?)\s*(萬|千)?')
            .firstMatch(text);
        if (amountMatch != null) {
          amount = double.tryParse(amountMatch.group(1)!) ?? 1;
          if (amountMatch.group(2) == '萬') amount *= 10000;
          if (amountMatch.group(2) == '千') amount *= 1000;
        }

        return ParsedIntent(IntentType.exchange, {
          'from': from,
          'to': to,
          'amount': amount.toString(),
        });
      }
    }

    // 7. 打招呼
    if (text.contains('你好') || text.contains('哈囉') || text.contains('嗨')) {
      return ParsedIntent(IntentType.greeting);
    }

    return ParsedIntent(IntentType.unknown);
  }

  /// 將「今天／明天／後天／下週X／M月D日」轉成日期（時間為 00:00）
  static DateTime resolveDay(String dayLabel, {DateTime? now}) {
    final base = now ?? DateTime.now();
    final today = DateTime(base.year, base.month, base.day);
    if (dayLabel.isEmpty || dayLabel.contains('今天')) return today;
    if (dayLabel.contains('明天')) return today.add(const Duration(days: 1));
    if (dayLabel.contains('後天')) return today.add(const Duration(days: 2));

    final nextWeek = RegExp(r'下週([一二三四五六日])?').firstMatch(dayLabel);
    if (nextWeek != null) {
      const weekdayMap = {
        '一': 1,
        '二': 2,
        '三': 3,
        '四': 4,
        '五': 5,
        '六': 6,
        '日': 7,
      };
      final daysToNextMonday = 8 - base.weekday;
      final target = nextWeek.group(1);
      final offset =
          daysToNextMonday + (target == null ? 0 : weekdayMap[target]! - 1);
      return today.add(Duration(days: offset));
    }

    final md = RegExp(r'(\d+)月(\d+)日').firstMatch(dayLabel);
    if (md != null) {
      final month = int.parse(md.group(1)!);
      final dayOfMonth = int.parse(md.group(2)!);
      var date = DateTime(base.year, month, dayOfMonth);
      if (date.isBefore(today)) {
        date = DateTime(base.year + 1, month, dayOfMonth);
      }
      return date;
    }
    return today;
  }

  /// 將口語時間字串（例如「明天下午3點」「下週一早上9點半」）轉成 DateTime
  static DateTime? parseTimeLabel(String timeLabel, {DateTime? now}) {
    if (timeLabel.isEmpty || timeLabel == '未指定時間') return null;
    final base = now ?? DateTime.now();
    final day = resolveDay(timeLabel, now: base);

    var hour = 9;
    var minute = 0;
    final hm = RegExp(r'(\d+):(\d+)').firstMatch(timeLabel);
    final hPoint = RegExp(r'(\d+)\s*點\s*(?:(半)|(\d+))?').firstMatch(timeLabel);
    if (hm != null) {
      hour = int.parse(hm.group(1)!);
      minute = int.parse(hm.group(2)!);
    } else if (hPoint != null) {
      hour = int.parse(hPoint.group(1)!);
      minute = hPoint.group(2) != null ? 30 : int.parse(hPoint.group(3) ?? '0');
    }

    final isAfternoon =
        timeLabel.contains('下午') ||
        timeLabel.contains('晚上') ||
        timeLabel.contains('傍晚');
    if (hm == null && hPoint == null) {
      // 只說時段、沒說幾點時的預設時間
      if (timeLabel.contains('凌晨')) hour = 0;
      if (timeLabel.contains('中午')) hour = 12;
      if (timeLabel.contains('下午')) hour = 14;
      if (timeLabel.contains('傍晚')) hour = 18;
      if (timeLabel.contains('晚上')) hour = 19;
    } else {
      // 中午1點 = 13:00；晚上12點 = 隔天 0:00；凌晨12點 = 0:00
      if (isAfternoon && hour < 12) {
        hour += 12;
      } else if (timeLabel.contains('晚上') && hour == 12) {
        hour = 24;
      }
      if (timeLabel.contains('中午') && hour < 11) hour += 12;
      if (timeLabel.contains('凌晨') && hour == 12) hour = 0;
    }
    hour = hour.clamp(0, 24);
    minute = minute.clamp(0, 59);
    return DateTime(day.year, day.month, day.day, hour, minute);
  }

  static const Map<String, String> _currencyAliases = {
    '新台幣': 'TWD',
    '台幣': 'TWD',
    '臺幣': 'TWD',
    'TWD': 'TWD',
    '美金': 'USD',
    '美元': 'USD',
    'USD': 'USD',
    '日幣': 'JPY',
    '日圓': 'JPY',
    '日元': 'JPY',
    'JPY': 'JPY',
    '港幣': 'HKD',
    'HKD': 'HKD',
    '人民幣': 'CNY',
    'CNY': 'CNY',
    '韓元': 'KRW',
    '韓幣': 'KRW',
    'KRW': 'KRW',
    '歐元': 'EUR',
    'EUR': 'EUR',
    '英鎊': 'GBP',
    'GBP': 'GBP',
    '泰銖': 'THB',
    'THB': 'THB',
    '新加坡幣': 'SGD',
    '新幣': 'SGD',
    'SGD': 'SGD',
    '澳幣': 'AUD',
    'AUD': 'AUD',
    '加幣': 'CAD',
    'CAD': 'CAD',
    '越南盾': 'VND',
    '馬幣': 'MYR',
    '披索': 'PHP',
    '印尼盾': 'IDR',
  };

  /// 依出現順序取出文字中的貨幣代碼（長名稱優先，避免「新台幣」重複匹配「台幣」）
  static List<String> _extractCurrencies(String text) {
    final names = _currencyAliases.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    final used = List<bool>.filled(text.length, false);
    final found = <MapEntry<int, String>>[];

    for (final name in names) {
      final upperText = text.toUpperCase();
      final upperName = name.toUpperCase();
      var start = 0;
      while (true) {
        final idx = upperText.indexOf(upperName, start);
        if (idx < 0) break;
        var overlap = false;
        for (var i = idx; i < idx + name.length; i++) {
          if (used[i]) overlap = true;
        }
        if (!overlap) {
          for (var i = idx; i < idx + name.length; i++) {
            used[i] = true;
          }
          found.add(MapEntry(idx, _currencyAliases[name]!));
        }
        start = idx + name.length;
      }
    }

    found.sort((a, b) => a.key.compareTo(b.key));
    return found.map((e) => e.value).toList();
  }
}

// ==========================================
// 3. 主畫面與核心互動邏輯 (UI & Controller)
// ==========================================

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _selectedIndex = 0;

  // 語音辨識與語音播報實例
  late stt.SpeechToText _speech;
  late FlutterTts _flutterTts;
  bool _speechAvailable = false;
  bool _isListening = false;
  bool _isTtsEnabled = true;
  String _currentWords = '';
  bool _speechSubmitted = false;
  // 正在啟動麥克風中（防止連點造成重複 listen）
  bool _isStarting = false;
  // Web：上一個瀏覽器辨識器是否已結束（收到 notListening / done）
  bool _webRecEnded = true;
  // 一次只聽一句（continuous = false）。實測 iPhone 上這個模式完全收不到文字，預設關閉
  bool _singleShot = false;
  // 錄音模式：錄完交給 Gemini 轉文字。iPhone 網頁版預設開啟，
  // 因為 iOS 的 Web Speech API 只有第一次收得到聲音
  bool _recordMode = kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  bool _isTranscribing = false;
  Timer? _recordLimitTimer;
  // 畫面上的除錯紀錄（手機看不到 console）
  final List<String> _debugLog = [];

  void _dbg(String msg) {
    final t = DateFormat('HH:mm:ss').format(DateTime.now());
    debugPrint('[dbg] $msg');
    _debugLog.add('$t  $msg');
    if (_debugLog.length > 80) _debugLog.removeAt(0);
  }

  // 聊天記錄與行事曆資料
  final List<ChatMessage> _messages = [];
  List<CalendarEvent> _events = [];

  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _initSpeechAndTts();
    _loadEvents();
    _addAssistantMessage(
      '你好！我是你的 Flutter 語音助理。\n你可以點擊下方麥克風說話，例如：\n• 「提醒我明天下午3點開專題會議」\n• 「幫我查明天的行程」\n• 「推薦花蓮旅遊行程」\n• 「晚上吃什麼？推薦拉麵」\n• 「台北天氣」\n• 「1000日圓換台幣」',
      speak: false,
    );
  }

  Future<void> _initSpeechAndTts() async {
    _speech = stt.SpeechToText();
    _flutterTts = FlutterTts();

    try {
      _speechAvailable = await _speech.initialize(
        onStatus: (status) {
          _dbg('status: $status');
          if (status == 'done' || status == 'notListening') {
            _webRecEnded = true;
            if (!mounted) return;
            if (_isListening) {
              setState(() => _isListening = false);
            }
            // 辨識自己結束但沒收到 finalResult 時（Web 常見），把已辨識的文字送出
            _submitSpeech();
          }
        },
        onError: (error) {
          _dbg('error: ${error.errorMsg}');
          if (!mounted) return;
          setState(() => _isListening = false);
          _submitSpeech();
          // 沒聽到聲音 / 沒辨識到內容屬於正常情況，不用跳錯誤
          const silentErrors = {
            'error_no_match',
            'error_speech_timeout',
            'no-speech',
            'aborted',
          };
          if (!silentErrors.contains(error.errorMsg)) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('語音辨識錯誤: ${error.errorMsg}')),
            );
          }
        },
      );
    } catch (e) {
      _dbg('init error: $e');
    }

    // 讓 stop() / speak() 等待播報真正結束，避免 TTS 佔用音訊時開麥克風
    _flutterTts.setStartHandler(() => _dbg('TTS start'));
    _flutterTts.setCompletionHandler(() => _dbg('TTS done'));
    _flutterTts.setCancelHandler(() => _dbg('TTS cancel'));
    _flutterTts.setErrorHandler((m) => _dbg('TTS error: $m'));
    await _flutterTts.awaitSpeakCompletion(true);
    _dbg('init: speech=$_speechAvailable web=$kIsWeb ios=${defaultTargetPlatform == TargetPlatform.iOS}');
    await _flutterTts.setLanguage('zh-TW');
    await _flutterTts.setSpeechRate(0.5);
    await _flutterTts.setPitch(1.0);
  }

  Future<void> _loadEvents() async {
    final prefs = await SharedPreferences.getInstance();
    final String? eventsJson = prefs.getString('calendar_events');
    if (eventsJson != null && mounted) {
      final List<dynamic> decoded = jsonDecode(eventsJson);
      setState(() {
        _events = decoded.map((e) => CalendarEvent.fromJson(e)).toList();
      });
    }
  }

  Future<void> _saveEvents() async {
    final prefs = await SharedPreferences.getInstance();
    final String encoded = jsonEncode(_events.map((e) => e.toJson()).toList());
    await prefs.setString('calendar_events', encoded);
  }

  /// 送出本次辨識結果；手動停止與 finalResult 可能都會觸發，只處理第一次
  void _submitSpeech() {
    final words = _currentWords.trim();
    if (_speechSubmitted || words.isEmpty) return;
    _speechSubmitted = true;
    _currentWords = '';
    _handleUserInput(words);
  }

  void _toggleListening() async {
    if (_isStarting) return;

    // iPhone 只允許「使用者按下按鈕時」開始的網頁語音播報，
    // 先在這裡停掉舊播報並解鎖，之後 AI 回覆才能出聲
    if (kIsWeb) {
      webTtsStop();
      webTtsUnlock();
    }

    if (_recordMode && kIsWeb) {
      await _toggleRecording();
      return;
    }

    if (!_speechAvailable) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('無法使用麥克風，請檢查權限或改用下方文字輸入。')));
      return;
    }

    if (_isListening) {
      await _speech.stop();
      if (!mounted) return;
      setState(() => _isListening = false);
      _submitSpeech();
      return;
    }

    _isStarting = true;
    try {
      if (kIsWeb) {
        // iPhone（Safari / iOS 上所有瀏覽器都是 WebKit）：
        // 1. 不能在按鈕之後先 await / delay，否則失去「使用者手勢」，麥克風收不到聲音
        // 2. 同一個 webkitSpeechRecognition 物件用過一次後常常就收不到音，
        //    所以每次都換一個新的辨識器
        // 3. 播報中的 TTS 會佔用音訊，先停掉（不 await，避免失去手勢）
        if (!_webRecEnded) {
          // 上一輪還在收尾（極少見），先中止並等它結束，避免舊事件干擾新的一輪
          await _speech.cancel();
          for (var i = 0; i < 20 && !_webRecEnded; i++) {
            await Future.delayed(const Duration(milliseconds: 50));
          }
        }
        await SpeechToTextPlatform.instance.initialize();
        _dbg('new web recognizer');
      } else {
        await _flutterTts.stop();
        // 上一輪辨識可能還沒完全結束，直接 listen 會 error_busy，先取消再稍等
        if (_speech.isListening) {
          await _speech.cancel();
        }
        await Future.delayed(const Duration(milliseconds: 300));
      }
      if (!mounted) return;

      _webRecEnded = false;
      setState(() {
        _isListening = true;
        _speechSubmitted = false;
        _currentWords = '';
      });

      if (!await _startListen()) {
        // 第一次失敗就重置後再試一次
        await _speech.cancel();
        await Future.delayed(const Duration(milliseconds: 500));
        if (!mounted) return;
        if (!await _startListen()) {
          if (!mounted) return;
          setState(() => _isListening = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('麥克風啟動失敗，請再按一次。')),
          );
        }
      }
    } finally {
      _isStarting = false;
    }
  }

  /// 錄音模式：第一次按開始錄音，再按一次（或 30 秒到）停止並交給 Gemini 轉文字
  Future<void> _toggleRecording() async {
    if (_isTranscribing) return;

    if (_isListening) {
      await _finishRecording();
      return;
    }

    if (!ApiServices.hasLlmKey) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('錄音模式需要 Gemini API 金鑰，請先到右上角設定輸入。')),
      );
      _openSettings();
      return;
    }
    if (!webRecorderSupported()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('這個瀏覽器不支援錄音，請改用文字輸入。')),
      );
      return;
    }

    _isStarting = true;
    try {
      _dbg('record start');
      await webRecorderStart();
      if (!mounted) return;
      setState(() {
        _isListening = true;
        _currentWords = '';
      });
      _recordLimitTimer?.cancel();
      _recordLimitTimer = Timer(const Duration(seconds: 30), () {
        if (_isListening && !_isTranscribing) _finishRecording();
      });
    } catch (e) {
      _dbg('record start failed: $e');
      webRecorderCancel();
      if (!mounted) return;
      setState(() => _isListening = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('無法開啟麥克風，請允許 Safari 使用麥克風。($e)')),
      );
    } finally {
      _isStarting = false;
    }
  }

  Future<void> _finishRecording() async {
    _recordLimitTimer?.cancel();
    setState(() {
      _isListening = false;
      _isTranscribing = true;
    });
    try {
      final wav = await webRecorderStop();
      _dbg('record stop: ${(wav.length * 3 / 4 / 1024).toStringAsFixed(0)} KB, transcribing');
      final text = await ApiServices.transcribeAudio(wav);
      _dbg('transcript: $text');
      if (!mounted) return;
      setState(() => _isTranscribing = false);
      if (text.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('沒有聽到說話內容，請再試一次。')),
        );
      } else {
        _handleUserInput(text);
      }
    } catch (e) {
      _dbg('transcribe failed: $e');
      if (!mounted) return;
      setState(() => _isTranscribing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('語音轉文字失敗：$e')),
      );
    }
  }

  /// 開始一輪語音辨識，成功回傳 true
  Future<bool> _startListen() async {
    _dbg('listen (singleShot=$_singleShot)');
    try {
      await _speech.listen(
        // 瀏覽器的語音辨識使用 BCP 47 格式（zh-TW）
        localeId: kIsWeb ? 'zh-TW' : 'zh_TW',
        listenFor: const Duration(seconds: 30),
        // 安靜多久自動結束。iPhone 模式沒有即時結果，計時器會在 iOS 送出文字前
        // 就把辨識停掉，所以交給 iOS 自己判斷說完
        pauseFor: _singleShot ? null : const Duration(seconds: 5),
        listenOptions: stt.SpeechListenOptions(
          // false → 瀏覽器 continuous=false、interimResults=false（一次一句）
          partialResults: !_singleShot,
          cancelOnError: true,
          listenMode: stt.ListenMode.confirmation,
        ),
        onResult: (result) {
          _dbg('result${result.finalResult ? '(final)' : ''}: ${result.recognizedWords}');
          if (!mounted || _speechSubmitted) return;
          setState(() {
            _currentWords = result.recognizedWords;
          });
          if (result.finalResult && _currentWords.trim().isNotEmpty) {
            setState(() => _isListening = false);
            _submitSpeech();
          }
        },
      );
      return true;
    } catch (e) {
      _dbg('listen failed: $e');
      return false;
    }
  }

  void _handleUserInput(String text) {
    if (kIsWeb) webTtsUnlock();
    final cleanText = text.trim();
    if (cleanText.isEmpty) return;

    setState(() {
      _messages.add(
        ChatMessage(
          text: cleanText,
          sender: MessageSender.user,
          timestamp: DateTime.now(),
        ),
      );
    });
    _scrollToBottom();

    // 執行意圖解析
    final intent = AssistantEngine.parse(cleanText);
    _executeIntent(intent, cleanText);
  }

  Future<void> _executeIntent(ParsedIntent intent, String rawText) async {
    switch (intent.type) {
      case IntentType.addCalendar:
        final title = intent.entities['title'] ?? '新行程';
        final timeLabel = intent.entities['timeLabel'] ?? '未指定時間';
        final newEvent = CalendarEvent(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          title: title,
          timeLabel: timeLabel,
          createdAt: DateTime.now(),
        );
        setState(() {
          _events.insert(0, newEvent);
        });
        _saveEvents();

        // 同步寫入系統行事曆（Android / iOS），失敗時仍保留 App 內記錄
        final startTime = AssistantEngine.parseTimeLabel(timeLabel);
        String syncNote;
        if (startTime == null) {
          syncNote = '\nℹ️ 未指定時間，只儲存在 App 行事曆（未寫入系統行事曆）';
        } else {
          final sysResult = await SystemCalendarService.addEvent(
            title: title,
            start: startTime,
            description: '由 CS 智慧語音助理新增（$timeLabel）',
          );
          syncNote = sysResult.success
              ? '\n✅ ${sysResult.message}'
              : '\nℹ️ 未寫入系統行事曆：${sysResult.message}';
        }

        _addAssistantMessage(
          '沒問題！已幫你記錄到行事曆：\n📅 時間：$timeLabel\n📝 事項：$title$syncNote',
          cardType: CardType.calendar,
        );
        break;

      case IntentType.queryCalendar:
        final dayLabel = intent.entities['day'] ?? '';
        if (dayLabel.isEmpty) {
          if (_events.isEmpty) {
            _addAssistantMessage('你的行事曆目前是空的，沒有任何待辦行程喔！');
          } else {
            final summary = _events
                .take(3)
                .map((e) => '• [${e.timeLabel}] ${e.title}')
                .join('\n');
            _addAssistantMessage(
              '你目前共有 ${_events.length} 筆行事曆記錄，最近幾筆為：\n$summary\n（可切換至「行事曆」分頁查看全部）',
            );
          }
        } else {
          final loadingIndex = _addAssistantMessage(
            '正在查詢$dayLabel的行程...',
            speak: false,
          );
          final day = AssistantEngine.resolveDay(dayLabel);
          final sys = await SystemCalendarService.eventsOn(day);
          final sysTitles = sys.events.map((e) => e['title']).toSet();
          // 「明天」要以「新增那天」為基準換算成實際日期再比對
          final dayKey = RegExp(r'今天|明天|後天|下週|\d+月\d+日');
          final localMatches = _events
              .where((e) => dayKey.hasMatch(e.timeLabel))
              .where(
                (e) => DateUtils.isSameDay(
                  AssistantEngine.resolveDay(e.timeLabel, now: e.createdAt),
                  day,
                ),
              )
              .where((e) => !sysTitles.contains(e.title))
              .map((e) => '• [${e.timeLabel}] ${e.title}');
          final lines = <String>[
            ...sys.events.map((e) => '• [${e['time']}] ${e['title']}'),
            ...localMatches,
          ];
          final dateText = '${day.month}/${day.day}';
          final buffer = StringBuffer();
          if (lines.isEmpty) {
            buffer.write('$dayLabel（$dateText）目前沒有任何行程喔！');
          } else {
            buffer.write(
              '$dayLabel（$dateText）的行程共 ${lines.length} 筆：\n${lines.join('\n')}',
            );
          }
          if (!sys.fromSystem && sys.note != null) {
            buffer.write('\n（系統行事曆：${sys.note}，以上僅顯示 App 內記錄）');
          }
          _updateAssistantMessage(loadingIndex, buffer.toString());
        }
        break;

      case IntentType.recommendTravel:
        final city = intent.entities['city'] ?? '';
        final results = city.isEmpty
            ? AssistantEngine.travelDatabase
            : AssistantEngine.travelDatabase
                  .where((item) => item['city'] == city)
                  .toList();
        _addAssistantMessage(
          city.isEmpty ? '為你精選了幾個熱門的台灣旅遊行程：' : '為你找到「$city」的推薦旅遊行程：',
          cardType: CardType.travel,
          recommendations: results,
        );
        break;

      case IntentType.recommendRestaurant:
        final keyword = intent.entities['keyword'] ?? '';
        final results = keyword.isEmpty
            ? AssistantEngine.restaurantDatabase
            : AssistantEngine.restaurantDatabase
                  .where(
                    (item) =>
                        item['category']!.contains(keyword) ||
                        item['city']!.contains(keyword),
                  )
                  .toList();
        final finalResults = results.isEmpty
            ? AssistantEngine.restaurantDatabase
            : results;
        _addAssistantMessage(
          keyword.isEmpty ? '肚子餓了嗎？為你推薦幾間高評價餐廳：' : '為你推薦與「$keyword」相關的精選餐廳：',
          cardType: CardType.restaurant,
          recommendations: finalResults,
        );
        break;

      case IntentType.weather:
        final city = intent.entities['city'] ?? '台北';
        final loadingIndex = _addAssistantMessage(
          '正在查詢「$city」的天氣...',
          speak: false,
        );
        try {
          final data = await ApiServices.fetchWeather(city);
          final summary =
              '以下是「$city」目前的天氣：\n'
              '${data['weather']}，氣溫 ${data['currentTemp']}（體感 ${data['feelsLike']}），'
              '濕度 ${data['humidity']}，風速 ${data['wind']}。';
          _updateAssistantMessage(
            loadingIndex,
            summary,
            cardType: CardType.weather,
            recommendations: [data],
          );
        } catch (e) {
          _updateAssistantMessage(loadingIndex, '查詢天氣失敗：$e\n請確認網路連線後再試一次。');
        }
        break;

      case IntentType.exchange:
        final from = intent.entities['from'] ?? 'USD';
        final to = intent.entities['to'] ?? 'TWD';
        final amount = double.tryParse(intent.entities['amount'] ?? '1') ?? 1;
        final loadingIndex = _addAssistantMessage('正在查詢匯率...', speak: false);
        try {
          final data = await ApiServices.fetchExchange(from, to, amount);
          final summary =
              '${data['amount']} ${ApiServices.currencyLabel(from)} ≈ ${data['result']}\n'
              '（1 $from = ${data['rate']} $to）';
          _updateAssistantMessage(
            loadingIndex,
            summary,
            cardType: CardType.exchange,
            recommendations: [data],
          );
        } catch (e) {
          _updateAssistantMessage(
            loadingIndex,
            '換算失敗：$e\n你可以試著說：「1000日圓換台幣」或「美金換台幣」。',
          );
        }
        break;

      case IntentType.greeting:
        _addAssistantMessage('哈囉！請問今天需要我幫你記錄行事曆，還是推薦旅遊與美食呢？');
        break;

      case IntentType.unknown:
        if (ApiServices.hasLlmKey) {
          final loadingIndex = _addAssistantMessage('讓我思考一下...', speak: false);
          try {
            final answer = await ApiServices.askLlm(rawText);
            _updateAssistantMessage(loadingIndex, answer);
          } catch (e) {
            _updateAssistantMessage(
              loadingIndex,
              '抱歉，我目前無法回答這個問題（$e）。\n你可以試著說：「提醒我明天開會」、「幫我查明天的行程」、「推薦花蓮旅遊」、「台北天氣」或「1000日圓換台幣」。',
            );
          }
        } else {
          _addAssistantMessage(
            '抱歉，我不太明白這句話的意思。\n'
            '想和 AI 自由對話，請點右上角的設定輸入 Gemini API 金鑰。\n'
            '你可以試著說：「提醒我明天開會」、「幫我查明天的行程」、「推薦花蓮旅遊」、「台北天氣」或「1000日圓換台幣」。',
          );
        }
        break;
    }
  }

  int _addAssistantMessage(
    String text, {
    bool speak = true,
    CardType cardType = CardType.none,
    List<Map<String, String>>? recommendations,
  }) {
    final index = _messages.length;
    setState(() {
      _messages.add(
        ChatMessage(
          text: text,
          sender: MessageSender.assistant,
          timestamp: DateTime.now(),
          cardType: cardType,
          recommendations: recommendations,
        ),
      );
    });
    _scrollToBottom();
    if (speak && _isTtsEnabled) {
      _speak(text);
    }
    return index;
  }

  /// 將「查詢中...」的訊息替換成實際結果
  void _updateAssistantMessage(
    int index,
    String text, {
    bool speak = true,
    CardType cardType = CardType.none,
    List<Map<String, String>>? recommendations,
  }) {
    if (!mounted || index < 0 || index >= _messages.length) return;
    setState(() {
      _messages[index] = ChatMessage(
        text: text,
        sender: MessageSender.assistant,
        timestamp: DateTime.now(),
        cardType: cardType,
        recommendations: recommendations,
      );
    });
    _scrollToBottom();
    if (speak && _isTtsEnabled) {
      _speak(text);
    }
  }

  void _stopTts() {
    if (kIsWeb) {
      webTtsStop();
    } else {
      _flutterTts.stop();
    }
  }

  void _speak(String text) {
    final clean = text.replaceAll(RegExp(r'[📅📝✅ℹ️•\n]', unicode: true), ' ');
    _dbg('TTS speak');
    if (kIsWeb) {
      // Web 用自己的播報（每次新的 utterance、正常語速），iPhone 上比 flutter_tts 可靠
      webTtsSpeak(clean).then((r) => _dbg('TTS: $r'));
    } else {
      _flutterTts.speak(clean);
    }
  }

  void _showDebugSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.75,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ListTile(
                  title: const Text('麥克風除錯'),
                  subtitle: Text('版本：$kBuildTag'),
                ),
                SwitchListTile(
                  title: const Text('錄音模式（Gemini 轉文字）'),
                  subtitle: const Text('iPhone 建議開啟，需要 Gemini API 金鑰'),
                  value: _recordMode,
                  onChanged: (v) {
                    setState(() => _recordMode = v);
                    setSheet(() {});
                  },
                ),
                SwitchListTile(
                  title: const Text('iPhone 模式（一次聽一句）'),
                  subtitle: const Text('iPhone 第二次收不到聲音時開啟'),
                  value: _singleShot,
                  onChanged: (v) {
                    setState(() => _singleShot = v);
                    setSheet(() {});
                  },
                ),
                SwitchListTile(
                  title: const Text('語音播報'),
                  value: _isTtsEnabled,
                  onChanged: (v) {
                    setState(() => _isTtsEnabled = v);
                    if (!v) _stopTts();
                    setSheet(() {});
                  },
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView(
                    reverse: true,
                    padding: const EdgeInsets.all(12),
                    children: _debugLog.reversed
                        .map((l) => Text(l,
                            style: const TextStyle(
                                fontFamily: 'monospace', fontSize: 12)))
                        .toList(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openSettings() async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => const ApiSettingsDialog(),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('API 設定已儲存')));
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  void dispose() {
    _recordLimitTimer?.cancel();
    if (kIsWeb) webRecorderCancel();
    _speech.stop();
    _flutterTts.stop();
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('CS 智慧語音助理'),
        centerTitle: true,
        actions: [
          IconButton(
            icon: Icon(_isTtsEnabled ? Icons.volume_up : Icons.volume_off),
            tooltip: _isTtsEnabled ? '關閉語音播報' : '開啟語音播報',
            onPressed: () {
              setState(() => _isTtsEnabled = !_isTtsEnabled);
              if (!_isTtsEnabled) _stopTts();
            },
          ),
          IconButton(
            icon: const Icon(Icons.bug_report_outlined),
            tooltip: '麥克風除錯',
            onPressed: _showDebugSheet,
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'API 設定',
            onPressed: _openSettings,
          ),
        ],
      ),
      body: _selectedIndex == 0 ? _buildChatTab() : _buildCalendarTab(),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (idx) => setState(() => _selectedIndex = idx),
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.mic_none),
            selectedIcon: Icon(Icons.mic),
            label: '語音助理',
          ),
          NavigationDestination(
            icon: Badge(
              label: Text('${_events.length}'),
              isLabelVisible: _events.isNotEmpty,
              child: const Icon(Icons.calendar_month_outlined),
            ),
            selectedIcon: const Icon(Icons.calendar_month),
            label: '我的行事曆',
          ),
        ],
      ),
    );
  }

  // 分頁 1：語音對話介面
  Widget _buildChatTab() {
    return Column(
      children: [
        // 快速指令提示列
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              _buildQuickChip('提醒我明天下午3點開會'),
              _buildQuickChip('推薦花蓮旅遊行程'),
              _buildQuickChip('推薦拉麵餐廳'),
              _buildQuickChip('查詢行事曆'),
              _buildQuickChip('台北今天天氣'),
              _buildQuickChip('1000日圓換台幣'),
            ],
          ),
        ),
        // 對話訊息清單
        Expanded(
          child: ListView.builder(
            controller: _scrollController,
            padding: const EdgeInsets.all(12),
            itemCount: _messages.length,
            itemBuilder: (context, index) =>
                _buildMessageBubble(_messages[index]),
          ),
        ),
        // 即時語音辨識預覽條
        if (_isListening || _isTranscribing)
          Container(
            width: double.infinity,
            color: Theme.of(context).colorScheme.primaryContainer,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _isTranscribing
                        ? '辨識中...'
                        : _recordMode && kIsWeb
                            ? '錄音中，說完再按一次麥克風'
                            : _currentWords.isEmpty
                                ? '正在聆聽，請說話...'
                                : _currentWords,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        // 底部輸入與麥克風控制列
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(8.0),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _textController,
                    decoration: InputDecoration(
                      hintText: '輸入指令或點擊右側麥克風...',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                    ),
                    onSubmitted: (val) {
                      _handleUserInput(val);
                      _textController.clear();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  icon: const Icon(Icons.send),
                  onPressed: () {
                    _handleUserInput(_textController.text);
                    _textController.clear();
                  },
                ),
                const SizedBox(width: 8),
                FloatingActionButton(
                  heroTag: 'mic_btn',
                  backgroundColor: _isListening
                      ? Colors.redAccent
                      : Theme.of(context).colorScheme.primary,
                  foregroundColor: _isListening
                      ? Colors.white
                      : Theme.of(context).colorScheme.onPrimary,
                  onPressed: _toggleListening,
                  child: Icon(_isListening ? Icons.stop : Icons.mic),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildQuickChip(String label) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      // 網頁版的中文字型較晚載入，ActionChip 不會重新計算寬度而截斷文字
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        onPressed: () => _handleUserInput(label),
        child: Text(label, style: const TextStyle(fontSize: 12)),
      ),
    );
  }

  Widget _buildMessageBubble(ChatMessage msg) {
    final isUser = msg.sender == MessageSender.user;
    final timeStr = DateFormat('HH:mm').format(msg.timestamp);

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.85,
        ),
        child: Column(
          crossAxisAlignment: isUser
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isUser
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                msg.text,
                style: TextStyle(
                  color: isUser
                      ? Theme.of(context).colorScheme.onPrimary
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 15,
                ),
              ),
            ),
            if (msg.recommendations != null && msg.recommendations!.isNotEmpty)
              ...msg.recommendations!.map(
                (item) => _buildRecommendationCard(msg.cardType, item),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 4, right: 4),
              child: Text(
                timeStr,
                style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRecommendationCard(CardType type, Map<String, String> item) {
    if (type == CardType.travel) {
      return Card(
        margin: const EdgeInsets.only(top: 8),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      '✈️ ${item['title']}',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  Chip(
                    label: Text(
                      item['duration'] ?? '',
                      style: const TextStyle(fontSize: 11),
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text('路線：${item['spots']}'),
              const SizedBox(height: 4),
              Text(
                '預估預算：${item['budget']}',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      );
    } else if (type == CardType.restaurant) {
      return Card(
        margin: const EdgeInsets.only(top: 8),
        child: ListTile(
          leading: const CircleAvatar(child: Icon(Icons.restaurant)),
          title: Text(
            '${item['name']} (${item['rating']})',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 4),
              Text(item['desc'] ?? ''),
              const SizedBox(height: 4),
              Text(
                '價位：${item['price']} • 地點：${item['city']}',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (type == CardType.weather) {
      final forecasts = <String>[
        for (var i = 1; i <= 3; i++)
          if ((item['day$i'] ?? '').isNotEmpty) item['day$i']!,
      ];
      return Card(
        margin: const EdgeInsets.only(top: 8),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.wb_cloudy,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${item['location']} 天氣',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    item['updated'] ?? '',
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    item['currentTemp'] ?? '-',
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        '${item['weather'] ?? ''}\n體感 ${item['feelsLike'] ?? '-'}',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  Chip(
                    avatar: const Icon(Icons.water_drop, size: 16),
                    label: Text(
                      '濕度 ${item['humidity'] ?? '-'}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                  Chip(
                    avatar: const Icon(Icons.air, size: 16),
                    label: Text(
                      '風速 ${item['wind'] ?? '-'}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              if (forecasts.isNotEmpty) ...[
                const Divider(height: 20),
                ...forecasts.map(
                  (line) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(line, style: const TextStyle(fontSize: 13)),
                  ),
                ),
              ],
              const SizedBox(height: 6),
              Text(
                '資料來源：${item['source'] ?? '-'}',
                style: const TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ],
          ),
        ),
      );
    } else if (type == CardType.exchange) {
      return Card(
        margin: const EdgeInsets.only(top: 8),
        child: ListTile(
          leading: const CircleAvatar(child: Icon(Icons.currency_exchange)),
          title: Text(
            '${item['amountText'] ?? ''} = ${item['result'] ?? ''}',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
          ),
          subtitle: Text(
            '1 ${item['from']} = ${item['rate']} ${item['to']}\n'
            '更新時間：${item['updated'] ?? ''}',
            style: const TextStyle(fontSize: 12),
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  // 分頁 2：行事曆管理介面
  Widget _buildCalendarTab() {
    if (_events.isEmpty) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.event_available, size: 64, color: Colors.grey),
            SizedBox(height: 16),
            Text(
              '目前沒有行事曆記錄',
              style: TextStyle(fontSize: 16, color: Colors.grey),
            ),
            SizedBox(height: 8),
            Text('試著對語音助理說：「提醒我明天下午3點開會」'),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: _events.length,
      itemBuilder: (context, index) {
        final event = _events[index];
        return Dismissible(
          key: Key(event.id),
          direction: DismissDirection.endToStart,
          background: Container(
            color: Colors.redAccent,
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: 20),
            child: const Icon(Icons.delete, color: Colors.white),
          ),
          onDismissed: (_) {
            setState(() => _events.removeAt(index));
            _saveEvents();
          },
          child: Card(
            child: ListTile(
              leading: const CircleAvatar(child: Icon(Icons.event_note)),
              title: Text(
                event.title,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Text('時間：${event.timeLabel}'),
              trailing: Text(
                DateFormat('MM/dd').format(event.createdAt),
                style: const TextStyle(color: Colors.grey),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 輸入 API 金鑰的對話框；金鑰只儲存在使用者自己的裝置
class ApiSettingsDialog extends StatefulWidget {
  const ApiSettingsDialog({super.key});

  @override
  State<ApiSettingsDialog> createState() => _ApiSettingsDialogState();
}

class _ApiSettingsDialogState extends State<ApiSettingsDialog> {
  final _gemini = TextEditingController(text: ApiServices.savedGeminiKey);
  final _weather = TextEditingController(text: ApiServices.savedWeatherKey);

  @override
  void dispose() {
    _gemini.dispose();
    _weather.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await ApiServices.saveKeys(gemini: _gemini.text, weather: _weather.text);
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('API 設定'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('金鑰只會儲存在這台裝置上。', style: TextStyle(fontSize: 13)),
            const SizedBox(height: 16),
            TextField(
              controller: _gemini,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Gemini API 金鑰',
                helperText: 'AI 自由對話需要',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _weather,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'WeatherAPI 金鑰（選填）',
                helperText: '未填時使用免金鑰的 Open-Meteo',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _save, child: const Text('儲存')),
      ],
    );
  }
}
