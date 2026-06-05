import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart';

const String tMapRestAppKey = 'UB77q6QLYq4F9m2dYyeJO4oKhchC8Rc87lK2tW9D';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '중간지점 추천',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: Colors.blue,
        useMaterial3: true,
      ),
      home: const TMapScreen(),
    );
  }
}

class PlaceItem {
  final String name;
  final String address;
  final double lat;
  final double lng;

  const PlaceItem({
    required this.name,
    required this.address,
    required this.lat,
    required this.lng,
  });
}

class TMapScreen extends StatefulWidget {
  const TMapScreen({super.key});

  @override
  State<TMapScreen> createState() => _TMapScreenState();
}

class _TMapScreenState extends State<TMapScreen> {
  late final WebViewController controller;

  final List<PlaceItem> places = [];

  String category = '식당';
  bool isLoading = false;
  bool mapReady = false;
  bool isPlacePanelExpanded = true;
  bool isControlPanelExpanded = true;
  String? errorText;

  double? gpsLat;
  double? gpsLng;

  double? startLat;
  double? startLng;

  double? endLat;
  double? endLng;

  double? midpointLat;
  double? midpointLng;

  @override
  void initState() {
    super.initState();

    controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            setState(() {
              mapReady = true;
            });
            debugPrint('지도 페이지 로드 완료');
          },
          onWebResourceError: (error) {
            setState(() {
              errorText = '지도 로딩 오류: ${error.description}';
            });
          },
        ),
      )
      ..addJavaScriptChannel(
        'Flutter',
        onMessageReceived: (msg) async {
          debugPrint('JS -> Flutter: ${msg.message}');

          try {
            final dynamic data = jsonDecode(msg.message);
            if (data is! Map) return;

            final type = data['type']?.toString();

            if (type == 'reset') {
              setState(() {
                endLat = null;
                endLng = null;
                midpointLat = null;
                midpointLng = null;
                places.clear();
                errorText = null;
              });
              return;
            }

            if (type == 'tap') {
              final role = data['role']?.toString() ?? '';
              final lat = _toDouble(data['lat']);
              final lng = _toDouble(data['lng']);

              if (lat == null || lng == null) return;

              setState(() {
                errorText = null;

                if (role == 'start') {
                  startLat = lat;
                  startLng = lng;
                  endLat = null;
                  endLng = null;
                  midpointLat = null;
                  midpointLng = null;
                  places.clear();
                } else if (role == 'end') {
                  endLat = lat;
                  endLng = lng;
                }
              });
            }

            if (type == 'midpoint') {
              final lat = _toDouble(data['lat']);
              final lng = _toDouble(data['lng']);

              if (lat == null || lng == null) {
                setState(() {
                  errorText = '중간지점 좌표를 읽지 못했습니다.';
                });
                return;
              }

              setState(() {
                midpointLat = lat;
                midpointLng = lng;
              });

              await fetchPlaces(lat, lng);
            }
          } catch (e) {
            setState(() {
              errorText = 'JS 메시지 처리 오류: $e';
            });
          }
        },
      )
      ..loadFlutterAsset('assets/index.html');
  }

  double? _toDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString());
  }

  String _formatCoord(double? lat, double? lng) {
    if (lat == null || lng == null) return '-';
    return '${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)}';
  }

  String _buildAddress(Map item) {
    final parts = <String>[
      item['upperAddrName']?.toString() ?? '',
      item['middleAddrName']?.toString() ?? '',
      item['lowerAddrName']?.toString() ?? '',
      item['detailAddrName']?.toString() ?? '',
      item['firstNo']?.toString() ?? '',
      item['secondNo']?.toString() ?? '',
    ].where((e) => e.trim().isNotEmpty).toList();

    if (parts.isEmpty) {
      return '주소 정보 없음';
    }
    return parts.join(' ');
  }

  double _degToRad(double deg) => deg * math.pi / 180.0;

  double _distanceKm(double lat1, double lng1, double lat2, double lng2) {
    const earthRadius = 6371.0;
    final dLat = _degToRad(lat2 - lat1);
    final dLng = _degToRad(lng2 - lng1);

    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_degToRad(lat1)) *
            math.cos(_degToRad(lat2)) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);

    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return earthRadius * c;
  }

  Future<void> useCurrentLocationAsStart() async {
    setState(() {
      errorText = null;
      isLoading = true;
    });

    try {
      if (!mapReady) {
        throw Exception('지도가 아직 준비되지 않았습니다. 잠시 후 다시 시도해주세요.');
      }

      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        throw Exception('휴대폰 위치 서비스(GPS)를 켜주세요.');
      }

      LocationPermission permission = await Geolocator.checkPermission();

      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.denied) {
        throw Exception('위치 권한이 거부되었습니다.');
      }

      if (permission == LocationPermission.deniedForever) {
        throw Exception('위치 권한이 영구 거부되었습니다. 설정에서 허용해주세요.');
      }

      final position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );

      gpsLat = position.latitude;
      gpsLng = position.longitude;

      startLat = position.latitude;
      startLng = position.longitude;
      endLat = null;
      endLng = null;
      midpointLat = null;
      midpointLng = null;
      places.clear();

      await controller.runJavaScript(
        'setStartPointFromFlutter(${position.latitude}, ${position.longitude});',
      );

      setState(() {});
    } catch (e) {
      setState(() {
        errorText = '현위치 가져오기 오류: $e';
      });
    } finally {
      setState(() {
        isLoading = false;
      });
    }
  }

  Future<void> fetchPlaces(double lat, double lng) async {
    setState(() {
      isLoading = true;
      errorText = null;
      places.clear();
    });

    try {
      final uri = Uri.https(
        'apis.openapi.sk.com',
        '/tmap/pois',
        {
          'version': '1',
          'format': 'json',
          'searchKeyword': category,
          'centerLat': lat.toString(),
          'centerLon': lng.toString(),
          'radius': '1',
          'count': '30',
          'searchtypCd': 'R',
          'reqCoordType': 'WGS84GEO',
          'resCoordType': 'WGS84GEO',
        },
      );

      final res = await http.get(
        uri,
        headers: {
          'appKey': tMapRestAppKey,
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 15));

      debugPrint('POI status: ${res.statusCode}');
      debugPrint('POI body: ${res.body}');

      if (res.statusCode != 200) {
        throw Exception('API 호출 실패(${res.statusCode}) - ${res.body}');
      }

      final dynamic data = jsonDecode(res.body);

      dynamic poiRaw;
      if (data is Map &&
          data['searchPoiInfo'] is Map &&
          data['searchPoiInfo']['pois'] is Map) {
        poiRaw = data['searchPoiInfo']['pois']['poi'];
      }

      final List<dynamic> poiList;
      if (poiRaw is List) {
        poiList = poiRaw;
      } else if (poiRaw is Map) {
        poiList = [poiRaw];
      } else {
        poiList = [];
      }

      final List<PlaceItem> temp = [];
      final Set<String> dedupe = {};

      for (final item in poiList) {
        if (item is! Map) continue;

        final parsedLat = _toDouble(item['frontLat']) ??
            _toDouble(item['noorLat']) ??
            _toDouble(item['centerLat']);

        final parsedLng = _toDouble(item['frontLon']) ??
            _toDouble(item['noorLon']) ??
            _toDouble(item['centerLon']);

        if (parsedLat == null || parsedLng == null) {
          continue;
        }

        final name = (item['name'] ?? '이름없음').toString();
        final address = _buildAddress(item);

        final key =
            '${name}_${parsedLat.toStringAsFixed(6)}_${parsedLng.toStringAsFixed(6)}';
        if (dedupe.contains(key)) continue;
        dedupe.add(key);

        temp.add(
          PlaceItem(
            name: name,
            address: address,
            lat: parsedLat,
            lng: parsedLng,
          ),
        );
      }

      temp.sort((a, b) {
        final da = _distanceKm(lat, lng, a.lat, a.lng);
        final db = _distanceKm(lat, lng, b.lat, b.lng);
        return da.compareTo(db);
      });

      final top5 = temp.take(30).toList();

      setState(() {
        places
          ..clear()
          ..addAll(top5);

        if (top5.isEmpty) {
          errorText = '검색 결과가 없습니다. 카테고리를 바꾸거나 지점을 다시 선택해보세요.';
        }
      });

      await controller.runJavaScript('clearPlaceMarkers();');

      for (final p in top5) {
        await controller.runJavaScript(
          'addPlaceMarker(${p.lat}, ${p.lng});',
        );
      }
    } catch (e) {
      setState(() {
        errorText = '장소 검색 오류: $e';
        places.clear();
      });

      await controller.runJavaScript('clearPlaceMarkers();');
    } finally {
      setState(() {
        isLoading = false;
      });
    }
  }

  Future<void> changeCategory(String c) async {
    setState(() {
      category = c;
    });

    if (midpointLat != null && midpointLng != null) {
      await fetchPlaces(midpointLat!, midpointLng!);
    }
  }

  void _handleControlPanelDrag(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;

    if (velocity > 150) {
      setState(() {
        isControlPanelExpanded = false;
      });
    } else if (velocity < -150) {
      setState(() {
        isControlPanelExpanded = true;
      });
    }
  }

  Widget _buildTopButtons() {
    return Row(
      children: [
        Expanded(
          child: ElevatedButton(
            onPressed: () => changeCategory('식당'),
            style: ElevatedButton.styleFrom(
              backgroundColor:
              category == '식당' ? Colors.orange : Colors.grey.shade300,
              foregroundColor:
              category == '식당' ? Colors.white : Colors.black,
            ),
            child: const Text('🍽 식당'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: ElevatedButton(
            onPressed: () => changeCategory('카페'),
            style: ElevatedButton.styleFrom(
              backgroundColor:
              category == '카페' ? Colors.brown : Colors.grey.shade300,
              foregroundColor:
              category == '카페' ? Colors.white : Colors.black,
            ),
            child: const Text('☕ 카페'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: ElevatedButton(
            onPressed: isLoading ? null : useCurrentLocationAsStart,
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.blue,
              foregroundColor: Colors.white,
            ),
            child: const Text('📍 현위치'),
          ),
        ),
      ],
    );
  }

  Widget _buildCoordinateBox() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.blueGrey.shade50,
        border: Border.all(color: Colors.blueGrey.shade200),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '좌표 정보',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text('GPS 현위치: ${_formatCoord(gpsLat, gpsLng)}'),
          Text('출발지(A): ${_formatCoord(startLat, startLng)}'),
          Text('도착지(B): ${_formatCoord(endLat, endLng)}'),
          Text('중간지점: ${_formatCoord(midpointLat, midpointLng)}'),
        ],
      ),
    );
  }

  Widget _buildStatusBox() {
    if (isLoading) {
      return const Padding(
        padding: EdgeInsets.only(top: 10),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 10),
            Text('처리 중입니다...'),
          ],
        ),
      );
    }

    if (errorText != null) {
      return Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.red.shade50,
          border: Border.all(color: Colors.red.shade200),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          errorText!,
          style: TextStyle(color: Colors.red.shade700),
        ),
      );
    }

    return const Padding(
      padding: EdgeInsets.only(top: 10),
      child: Text(
        '현위치 버튼 또는 지도 터치로 좌표를 선택하세요.',
        style: TextStyle(fontSize: 13),
      ),
    );
  }

  Widget _buildControlPanel() {
    return GestureDetector(
      onVerticalDragEnd: _handleControlPanelDrag,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 8, 12, 6),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: Colors.grey.shade300),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.06),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.grey.shade400,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      isControlPanelExpanded
                          ? '아래로 쓸어내리면 숨김'
                          : '위로 쓸어올리면 다시 펼침',
                      style: TextStyle(
                        color: Colors.grey.shade700,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            AnimatedCrossFade(
              firstChild: const SizedBox.shrink(),
              secondChild: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: Column(
                  children: [
                    _buildTopButtons(),
                    _buildCoordinateBox(),
                    _buildStatusBox(),
                  ],
                ),
              ),
              crossFadeState: isControlPanelExpanded
                  ? CrossFadeState.showSecond
                  : CrossFadeState.showFirst,
              duration: const Duration(milliseconds: 220),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlaceList() {
    if (places.isEmpty) {
      return const Center(
        child: Text('추천 장소가 여기에 표시됩니다.'),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: places.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, i) {
        final p = places[i];

        return ListTile(
          dense: true,
          leading: CircleAvatar(
            backgroundColor:
            category == '식당' ? Colors.orange.shade100 : Colors.brown.shade100,
            child: Text('${i + 1}'),
          ),
          title: Text(
            p.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            p.address,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.place_outlined),
          onTap: () async {
            await controller.runJavaScript(
              'focusPlace(${p.lat}, ${p.lng});',
            );
          },
        );
      },
    );
  }

  Widget _buildPlacePanel() {
    final int placeCount = places.length;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
      height: isPlacePanelExpanded ? 240 : 58,
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.06),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(14),
            ),
            onTap: () {
              setState(() {
                isPlacePanelExpanded = !isPlacePanelExpanded;
              });
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              child: Row(
                children: [
                  const Icon(Icons.list_alt, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '추천 $category 리스트${placeCount > 0 ? ' ($placeCount)' : ''}',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Icon(
                    isPlacePanelExpanded
                        ? Icons.keyboard_arrow_down
                        : Icons.keyboard_arrow_up,
                  ),
                ],
              ),
            ),
          ),
          if (isPlacePanelExpanded) const Divider(height: 1),
          if (isPlacePanelExpanded)
            Expanded(
              child: _buildPlaceList(),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('중간지점 추천'),
        centerTitle: true,
      ),
      body: Column(
        children: [
          Expanded(
            flex: 3,
            child: WebViewWidget(controller: controller),
          ),
          _buildControlPanel(),
          _buildPlacePanel(),
        ],
      ),
    );
  }
}