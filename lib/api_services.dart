import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// 可直接顯示給使用者的服務錯誤
class ApiException implements Exception {
  final String message;

  const ApiException(this.message);

  @override
  String toString() => message;
}

/// 外部 API 服務：天氣（WeatherAPI / Open-Meteo）、匯率換算、LLM 對話（Gemini）
class ApiServices {
  // ---------- 金鑰讀取 ----------
  // 來源一：編譯時以 --dart-define-from-file=.env 帶入（會寫進編譯結果，請勿用於公開網站）
  // 來源二：App 內「API 設定」輸入，只存在使用者自己的裝置
  static const _builtInGeminiKey = String.fromEnvironment('GEMINI_API_KEY');
  static const _builtInWeatherKey = String.fromEnvironment('WEATHER_API_KEY');

  static const _geminiPref = 'gemini_api_key';
  static const _weatherPref = 'weather_api_key';

  static String _savedGeminiKey = '';
  static String _savedWeatherKey = '';

  static String get savedGeminiKey => _savedGeminiKey;

  static String get savedWeatherKey => _savedWeatherKey;

  static String get _geminiKey =>
      _savedGeminiKey.isNotEmpty ? _savedGeminiKey : _builtInGeminiKey;

  static String get _weatherKey =>
      _savedWeatherKey.isNotEmpty ? _savedWeatherKey : _builtInWeatherKey;

  static bool get hasLlmKey => _geminiKey.isNotEmpty;

  static Future<void> loadKeys() async {
    final prefs = await SharedPreferences.getInstance();
    _savedGeminiKey = prefs.getString(_geminiPref) ?? '';
    _savedWeatherKey = prefs.getString(_weatherPref) ?? '';
  }

  static Future<void> saveKeys({
    required String gemini,
    required String weather,
  }) async {
    _savedGeminiKey = gemini.trim();
    _savedWeatherKey = weather.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_geminiPref, _savedGeminiKey);
    await prefs.setString(_weatherPref, _savedWeatherKey);
  }

  // ---------- 城市座標（用座標查詢，避免同名地點查錯，例如新北、馬祖、澎湖） ----------
  static const Map<String, (double, double)> cityCoordinates = {
    '台北': (25.04, 121.56),
    '新北': (25.01, 121.46),
    '桃園': (24.99, 121.30),
    '新竹': (24.80, 120.97),
    '苗栗': (24.56, 120.82),
    '台中': (24.15, 120.67),
    '彰化': (24.08, 120.54),
    '南投': (23.91, 120.69),
    '雲林': (23.71, 120.54),
    '嘉義': (23.48, 120.45),
    '台南': (22.99, 120.20),
    '高雄': (22.63, 120.30),
    '屏東': (22.67, 120.49),
    '宜蘭': (24.75, 121.75),
    '花蓮': (23.98, 121.60),
    '台東': (22.76, 121.14),
    '澎湖': (23.57, 119.58),
    '金門': (24.43, 118.32),
    '馬祖': (26.16, 119.95),
    '基隆': (25.13, 121.74),
    '東京': (35.68, 139.69),
    '大阪': (34.69, 135.50),
    '京都': (35.01, 135.77),
    '札幌': (43.06, 141.35),
    '首爾': (37.57, 126.98),
    '釜山': (35.18, 129.08),
    '曼谷': (13.75, 100.50),
    '香港': (22.30, 114.17),
    '澳門': (22.20, 113.55),
    '新加坡': (1.35, 103.82),
    '吉隆坡': (3.14, 101.69),
    '倫敦': (51.51, -0.13),
    '巴黎': (48.86, 2.35),
    '紐約': (40.71, -74.01),
    '洛杉磯': (34.05, -118.24),
    '舊金山': (37.77, -122.42),
    '雪梨': (-33.87, 151.21),
    '北京': (39.90, 116.41),
    '上海': (31.23, 121.47),
    '深圳': (22.54, 114.06),
    '廣州': (23.13, 113.26),
  };

  /// Open-Meteo 使用的 WMO 天氣代碼
  static const Map<int, String> _wmoToZh = {
    0: '晴朗',
    1: '大致晴朗',
    2: '多雲時晴',
    3: '陰天',
    45: '有霧',
    48: '霧凇',
    51: '毛毛雨',
    53: '毛毛雨',
    55: '細雨',
    56: '凍毛毛雨',
    57: '凍毛毛雨',
    61: '小雨',
    63: '中雨',
    65: '大雨',
    66: '凍雨',
    67: '凍雨',
    71: '小雪',
    73: '中雪',
    75: '大雪',
    77: '雪粒',
    80: '短暫小雨',
    81: '短暫陣雨',
    82: '強陣雨',
    85: '短暫小雪',
    86: '短暫大雪',
    95: '雷雨',
    96: '雷雨伴隨小冰雹',
    99: '雷雨伴隨冰雹',
  };

  // ---------- 天氣查詢 ----------
  /// 有 WeatherAPI 金鑰時優先使用；沒有金鑰或查詢失敗時改用免金鑰的 Open-Meteo
  static Future<Map<String, String>> fetchWeather(
    String cityZh, {
    http.Client? client,
  }) async {
    final coordinates = cityCoordinates[cityZh];
    if (coordinates == null) throw ApiException('目前不支援「$cityZh」的天氣查詢');

    final c = client ?? http.Client();
    try {
      if (_weatherKey.isNotEmpty) {
        try {
          return await _fetchWeatherApi(c, cityZh, coordinates);
        } catch (_) {
          // 金鑰失效或服務異常，改用下方的 Open-Meteo
        }
      }
      return await _fetchOpenMeteo(c, cityZh, coordinates);
    } on ApiException {
      rethrow;
    } catch (_) {
      throw const ApiException('無法連線到天氣服務');
    } finally {
      if (client == null) c.close();
    }
  }

  static Future<Map<String, String>> _fetchWeatherApi(
    http.Client client,
    String city,
    (double, double) at,
  ) async {
    final uri = Uri.https('api.weatherapi.com', '/v1/forecast.json', {
      'key': _weatherKey,
      'q': '${at.$1},${at.$2}',
      'days': '3',
      'lang': 'zh_tw',
    });
    final res = await client.get(uri).timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      throw ApiException('WeatherAPI 回應錯誤（${res.statusCode}）');
    }
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    final now = data['current'];
    final days = data['forecast']['forecastday'] as List;
    return _weatherResult(
      city: city,
      weather: '${now['condition']['text']}',
      temp: now['temp_c'],
      feelsLike: now['feelslike_c'],
      humidity: now['humidity'],
      wind: now['wind_kph'],
      updated: '${now['last_updated']}',
      source: 'WeatherAPI',
      days: [
        for (final d in days)
          (
            date: '${d['date']}',
            weather: '${d['day']['condition']['text']}',
            min: d['day']['mintemp_c'],
            max: d['day']['maxtemp_c'],
            rain: d['day']['daily_chance_of_rain'],
          ),
      ],
    );
  }

  static Future<Map<String, String>> _fetchOpenMeteo(
    http.Client client,
    String city,
    (double, double) at,
  ) async {
    final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': '${at.$1}',
      'longitude': '${at.$2}',
      'current':
          'temperature_2m,relative_humidity_2m,apparent_temperature,'
          'weather_code,wind_speed_10m',
      'daily':
          'weather_code,temperature_2m_max,temperature_2m_min,'
          'precipitation_probability_max',
      'forecast_days': '3',
      'timezone': 'auto',
    });
    final res = await client.get(uri).timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw ApiException('天氣服務回應錯誤（${res.statusCode}）');
    }
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    final now = data['current'];
    final daily = data['daily'];
    final dates = daily['time'] as List;
    return _weatherResult(
      city: city,
      weather: _wmoToZh[now['weather_code']] ?? '未知',
      temp: now['temperature_2m'],
      feelsLike: now['apparent_temperature'],
      humidity: now['relative_humidity_2m'],
      wind: now['wind_speed_10m'],
      updated: '${now['time']}'.replaceAll('T', ' '),
      source: 'Open-Meteo',
      days: [
        for (var i = 0; i < dates.length; i++)
          (
            date: '${dates[i]}',
            weather: _wmoToZh[daily['weather_code'][i]] ?? '未知',
            min: daily['temperature_2m_min'][i],
            max: daily['temperature_2m_max'][i],
            rain: daily['precipitation_probability_max'][i],
          ),
      ],
    );
  }

  static Map<String, String> _weatherResult({
    required String city,
    required String weather,
    required dynamic temp,
    required dynamic feelsLike,
    required dynamic humidity,
    required dynamic wind,
    required String updated,
    required String source,
    required List<
      ({String date, String weather, dynamic min, dynamic max, dynamic rain})
    >
    days,
  }) {
    String fmt(dynamic v) => v == null ? '-' : '$v';
    const labels = ['今天', '明天', '後天'];
    return {
      'location': city,
      'weather': weather,
      'currentTemp': '${fmt(temp)}°C',
      'feelsLike': '${fmt(feelsLike)}°C',
      'humidity': '${fmt(humidity)}%',
      'wind': '${fmt(wind)} km/h',
      'updated': updated,
      'source': source,
      for (var i = 0; i < days.length && i < 3; i++)
        'day${i + 1}':
            '${labels[i]} ${days[i].date.substring(5).replaceAll('-', '/')}　'
            '${days[i].weather}　${fmt(days[i].min)}~${fmt(days[i].max)}°C　'
            '降雨 ${fmt(days[i].rain)}%',
    };
  }

  // ---------- 匯率換算（ExchangeRate-API 免費端點） ----------
  static const Map<String, String> currencyToZh = {
    'TWD': '新台幣',
    'USD': '美元',
    'JPY': '日圓',
    'HKD': '港幣',
    'CNY': '人民幣',
    'KRW': '韓元',
    'EUR': '歐元',
    'GBP': '英鎊',
    'THB': '泰銖',
    'SGD': '新加坡幣',
    'AUD': '澳幣',
    'CAD': '加幣',
    'VND': '越南盾',
    'MYR': '馬幣',
    'PHP': '披索',
    'IDR': '印尼盾',
  };

  static String currencyLabel(String code) {
    final zh = currencyToZh[code];
    return zh == null ? code : '$zh（$code）';
  }

  /// 去除多餘的 0；小於 1 的數值保留更多位數，避免越南盾等匯率變成 0
  static String trimNumber(double v) {
    final s = v.toStringAsFixed(v != 0 && v.abs() < 1 ? 6 : 2);
    return s.replaceFirst(RegExp(r'\.?0+$'), '');
  }

  static Future<Map<String, String>> fetchExchange(
    String from,
    String to,
    double amount,
  ) async {
    final uri = Uri.parse('https://open.er-api.com/v6/latest/$from');
    final res = await http.get(uri).timeout(const Duration(seconds: 20));

    if (res.statusCode != 200) {
      throw ApiException('匯率服務回應錯誤（${res.statusCode}）');
    }

    final decoded = jsonDecode(utf8.decode(res.bodyBytes));
    if (decoded['result'] != 'success') {
      throw ApiException('匯率服務查詢失敗');
    }

    final rate = (decoded['rates'] as Map<String, dynamic>?)?[to];
    if (rate == null) {
      throw ApiException('不支援的貨幣代碼：$to');
    }

    final rateNum = (rate as num).toDouble();
    final converted = amount * rateNum;

    return {
      'from': from,
      'to': to,
      'amount': trimNumber(amount),
      'amountText': '${trimNumber(amount)} ${currencyLabel(from)}',
      'rate': trimNumber(rateNum),
      'result': '${trimNumber(converted)} ${currencyLabel(to)}',
      'updated': '${decoded['time_last_update_utc'] ?? ''}',
    };
  }

  // ---------- LLM 對話（Google Gemini） ----------
  /// 依序嘗試，前面的模型忙線、逾時或下架時自動換下一個
  static const List<String> _geminiModels = [
    'gemini-flash-lite-latest',
    'gemini-3.5-flash-lite',
    'gemini-3.1-flash-lite',
  ];

  static Future<String> askLlm(String userText, {http.Client? client}) async {
    if (!hasLlmKey) throw const ApiException('尚未設定 Gemini API 金鑰');

    final body = jsonEncode({
      'systemInstruction': {
        'parts': [
          {
            'text':
                '你是「CS 智慧語音助理」，請一律使用繁體中文（台灣）回答。'
                '語氣親切、簡潔，最多 80 個字，適合語音朗讀。'
                '不要使用 Markdown、條列符號或 Emoji。',
          },
        ],
      },
      'contents': [
        {
          'role': 'user',
          'parts': [
            {'text': userText},
          ],
        },
      ],
      'generationConfig': {'maxOutputTokens': 1024},
    });
    return _callGemini(body, client: client);
  }

  /// 語音轉文字：把錄音（WAV base64）交給 Gemini 逐字轉寫
  /// （iPhone 網頁版的 Web Speech API 不可靠，改用這個）
  static Future<String> transcribeAudio(
    String wavBase64, {
    http.Client? client,
  }) async {
    if (!hasLlmKey) throw const ApiException('尚未設定 Gemini API 金鑰');

    final body = jsonEncode({
      'contents': [
        {
          'role': 'user',
          'parts': [
            {
              'text':
                  '請把這段語音逐字轉寫成繁體中文（台灣）文字。'
                  '只輸出說話內容本身，不要加引號、說明或標點以外的任何東西。'
                  '如果聽不到任何人說話，只輸出 [無語音]。',
            },
            {
              'inlineData': {'mimeType': 'audio/wav', 'data': wavBase64},
            },
          ],
        },
      ],
      'generationConfig': {'maxOutputTokens': 512, 'temperature': 0},
    });
    final text = await _callGemini(body, client: client);
    final cleaned = text.replaceAll('[無語音]', '').trim();
    return cleaned;
  }

  /// 依序嘗試各個 Gemini 模型，回傳第一個成功的文字結果
  static Future<String> _callGemini(String body, {http.Client? client}) async {
    final c = client ?? http.Client();
    var lastError = 'AI 服務目前無法使用，請稍後再試';
    try {
      for (final model in _geminiModels) {
        final http.Response res;
        try {
          res = await c
              .post(
                Uri.https(
                  'generativelanguage.googleapis.com',
                  '/v1beta/models/$model:generateContent',
                ),
                headers: {
                  'x-goog-api-key': _geminiKey,
                  'Content-Type': 'application/json',
                },
                body: body,
              )
              .timeout(const Duration(seconds: 20));
        } on TimeoutException {
          lastError = 'AI 服務回應逾時，請稍後再試';
          continue;
        } on Exception {
          lastError = '無法連線到 AI 服務，請檢查網路';
          continue;
        }

        if (const [400, 401, 403].contains(res.statusCode)) {
          throw const ApiException('Gemini API 金鑰無效或沒有權限，請到右上角設定檢查');
        }
        if (res.statusCode != 200) {
          lastError = res.statusCode == 429
              ? 'AI 使用量已達上限，請稍後再試'
              : 'AI 服務忙線中（${res.statusCode}），請稍後再試';
          continue;
        }

        final decoded = jsonDecode(utf8.decode(res.bodyBytes));
        final parts = decoded['candidates']?[0]?['content']?['parts'];
        final text = parts is List
            ? parts
                  .where((p) => p['thought'] != true)
                  .map((p) => p['text'] ?? '')
                  .join()
                  .trim()
            : '';
        if (text.isNotEmpty) return text;
        lastError = 'AI 沒有產生回覆';
      }
      throw ApiException(lastError);
    } finally {
      if (client == null) c.close();
    }
  }
}
