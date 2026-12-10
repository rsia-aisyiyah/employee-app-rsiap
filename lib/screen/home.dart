import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:get_storage/get_storage.dart';
import 'package:rsia_employee_app/api/request.dart';
import 'package:rsia_employee_app/config/colors.dart';
import 'package:rsia_employee_app/config/config.dart';
import 'package:rsia_employee_app/config/string.dart';
import 'package:rsia_employee_app/utils/msg.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:rsia_employee_app/components/skeletons/skeleton_home.dart';
import 'package:rsia_employee_app/utils/icon_mapper.dart';
import 'package:rsia_employee_app/utils/menu_navigator.dart';
import 'package:rsia_employee_app/screen/menu/mood_checkin.dart';
import 'package:rsia_employee_app/components/cards/card_health_widget.dart';
import 'package:rsia_employee_app/components/cards/card_undangan_ticket.dart';
import 'package:rsia_employee_app/components/cards/card_tindak_lanjut_ticket.dart';
import 'package:rsia_employee_app/components/cards/card_mutu_ticket.dart';
import 'package:rsia_employee_app/models/inmut_model.dart';
import 'package:rsia_employee_app/api/mutu_api.dart';
import 'package:rsia_employee_app/screen/menu/surat_internal/surat_internal_screen.dart';
import 'package:rsia_employee_app/components/cards/card_mading_board.dart';
import 'package:rsia_employee_app/screen/menu/approval_cuti.dart';
import 'package:rsia_employee_app/screen/menu/approval_lembur.dart';
import 'package:rsia_employee_app/screen/menu/presensi_dokter_dpjp.dart';
import 'package:rsia_employee_app/components/cards/card_helpdesk_ticket.dart';

class _MenuCategory {
  final String title;
  final IconData icon;
  final Color themeColor;
  final List<String> keywords;
  final List<Map> items;

  _MenuCategory({
    required this.title,
    required this.icon,
    required this.themeColor,
    required this.keywords,
    List<Map>? items,
  }) : items = items ?? [];
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final box = GetStorage();

  bool isLoading = true; // Set to true by default to avoid flickering
  int selectedTab = 0;
  String nik = "";
  Map _bio = {};
  Map _jadwal = {};
  Map _rekapPresensi = {};
  Map<String, dynamic> _dpjpStatus = {};
  bool _dpjpFetchTriggered = false;
  List _menus = [];
  List<String> _favoriteKeys = [];
  Timer? _timer;
  DateTime _now = DateTime.now();

  // ── Undangan Ticket ─────────────────────────────────────────────────────
  List<Map<String, dynamic>> _upcomingUndangan = [];

  // ── Tindak Lanjut Rapat ─────────────────────────────────────────────────
  List<Map<String, dynamic>> _assignedTindakLanjut = [];

  // ── Indikator Mutu Unit ─────────────────────────────────────────────────
  List<InmutUnitItem> _pendingMutuUnits = [];

  // ── Pending PJ Approval ─────────────────────────────────────────────────
  List<Map<String, dynamic>> _pendingPjSurat = [];

  // ── Approval Cuti & Lembur ──────────────────────────────────────────────
  List<Map<String, dynamic>> _pendingApprovalCuti = [];
  List<Map<String, dynamic>> _pendingApprovalLembur = [];

  // ── Helpdesk Tickets ────────────────────────────────────────────────────
  List<Map<String, dynamic>> _unclosedHelpdesk = [];

  // ── Selected Mading Tab ─────────────────────────────────────────────────
  String _selectedMadingKey = 'undangan';

  // ── Mood ────────────────────────────────────────────────────────────────
  bool _moodDone = false;
  String? _todayMood; // 'berat' | 'kurang_oke' | 'baik' | 'luar_biasa'
  final List<Map<String, dynamic>> _moodOptions = [
    {
      'label': 'Berat',
      'emoji': '😔',
      'value': 'berat',
      'color': const Color(0xFFEF4444)
    },
    {
      'label': 'Kurang oke',
      'emoji': '😐',
      'value': 'kurang_oke',
      'color': const Color(0xFFEAB308)
    },
    {
      'label': 'Baik',
      'emoji': '😊',
      'value': 'baik',
      'color': const Color(0xFF0EA5E9)
    },
    {
      'label': 'Luar biasa!',
      'emoji': '🤩',
      'value': 'luar_biasa',
      'color': const Color(0xFF10B981)
    },
  ];

  @override
  void initState() {
    super.initState();
    _loadFavorites();
    _initialize();
    _startTimer();
  }

  void _startTimer() {
    _timer = Timer.periodic(const Duration(seconds: 10), (timer) {
      if (mounted) {
        setState(() {
          _now = DateTime.now();
        });
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _initialize() async {
    if (mounted) {
      setState(() {
        isLoading = true;
      });
    }

    await _getBio();
    await _getMenus();
    if (_hasDpjpAccess) {
      await _getDpjpStatus();
    } else {
      await _getJadwal();
      await _getPresensiStatus();
    }
    await _getMoodStatus();
    await _getUpcomingUndangan();
    await _getAssignedTindakLanjut();
    await _getPendingPjSurat();
    await _getPendingMutuUnits();
    await _getPendingApprovalCuti();
    await _getPendingApprovalLembur();
    await _getUnclosedHelpdesk();
    _autoSelectMadingKey();

    if (mounted) {
      setState(() {
        isLoading = false;
      });
    }
  }

  Future<void> _getBio() async {
    try {
      var res = await Api().getData("/pegawai/${box.read('sub')}");
      var body = json.decode(res.body);

      if (res.statusCode == 200) {
        if (mounted) {
          setState(() {
            _bio = body['data'];
          });
        }
      }
    } catch (e) {
      print("DEBUG BIO: Error fetching bio: $e");
    }
  }

  Future<void> _getJadwal() async {
    try {
      var res = await Api().getData("/pegawai/${box.read('sub')}/jadwal");
      var body = json.decode(res.body);
      if (res.statusCode == 200) {
        if (mounted) {
          setState(() {
            if (body['data'] is List) {
              _jadwal = body['data'].isNotEmpty
                  ? body['data'][0]['jam_masuk'] ?? {}
                  : {};
            } else {
              _jadwal = body['data']['jam_masuk'] ?? {};
            }
          });
        }
      }
    } catch (e) {
      print("DEBUG JADWAL: Error fetching jadwal: $e");
    }
  }

  Future<void> _getPresensiStatus() async {
    String endpoint = "/presensi-online/status";

    if (_bio.isNotEmpty && _bio['nik'] != null) {
      endpoint += "?nik=${_bio['nik']}";
    }

    try {
      var res = await Api().getData(endpoint);

      if (res.statusCode == 200) {
        var body = json.decode(res.body);
        if (mounted) {
          setState(() {
            var data = body['data'];
            _rekapPresensi = data is Map ? data : {};
          });
        }
      }
    } catch (e) {
      print("DEBUG PRESENSI: Error fetching status: $e");
    }
  }

  bool get _hasDpjpAccess {
    bool checkList(List items) {
      for (final m in items) {
        if (m is Map) {
          final route = (m['route'] ?? m['url'] ?? '').toString().toLowerCase();
          if (route == 'presensi_dokter_dpjp' ||
              route == 'menu_presensi_dpjp' ||
              route == 'menu_presensi_dokter_dpjp' ||
              route == 'dokter_dpjp') {
            return true;
          }
          if (m['children'] is List && checkList(m['children'] as List)) {
            return true;
          }
        }
      }
      return false;
    }

    return checkList(_menus);
  }

  Future<void> _getDpjpStatus() async {
    final targetNik = (_bio['nik'] ?? box.read('sub') ?? '').toString().trim();
    if (targetNik.isEmpty) return;

    try {
      final res =
          await Api().getData("/presensi-dokter-dpjp/status?nik=$targetNik");
      if (res.statusCode == 200) {
        final body = json.decode(res.body);
        if (body['success'] == true && body['data'] is Map && mounted) {
          setState(() {
            _dpjpStatus = Map<String, dynamic>.from(body['data'] as Map);
          });
        }
      }
    } catch (e) {
      debugPrint("DEBUG DPJP STATUS: Error fetching status: $e");
    }
  }

  Future<void> _getMenus() async {
    try {
      var res =
          await Api().getData("/menu-management/user-menus?platform=mobile");
      var body = json.decode(res.body);
      if (res.statusCode == 200) {
        if (mounted) {
          setState(() {
            _menus = body['data'] ?? [];
            _loadFavorites();
          });
        }
      }
    } catch (e) {
      print("DEBUG MENUS: Error fetching menus: $e");
    }
  }

  Future<void> _getMoodStatus() async {
    try {
      final nik = box.read('sub');
      final res = await Api().getData('/sdi/mood/today?nik=$nik');
      if (res.statusCode == 200) {
        final body = json.decode(res.body);
        if (mounted) {
          setState(() {
            _moodDone = body['already_done'] == true;
            _todayMood = body['data']?['mood'];
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _getUpcomingUndangan() async {
    try {
      final nik = box.read('sub');
      if (nik == null) return;
      var payload = {
        "scopes": [
          {
            "name": "filterByPenerima",
            "parameters": [nik]
          }
        ],
        "sort": [
          {"field": "tanggal", "direction": "desc"}
        ]
      };
      var res = await Api().postData(payload, '/undangan/search');
      if (res.statusCode == 200) {
        var body = json.decode(res.body);
        List items = body['data'] ?? [];
        final now = DateTime.now();
        final todayStart = DateTime(now.year, now.month, now.day);

        List<Map<String, dynamic>> upcoming = [];

        for (var item in items) {
          if (item is Map) {
            // FILTER: Hanya tampilkan jika surat undangan sudah disetujui
            final surat = item['surat'];
            if (surat is Map) {
              final status = surat['status']?.toString().toLowerCase();
              if (status != 'disetujui') {
                continue; // Jangan infokan jika belum disetujui!
              }
            } else {
              final status = item['status']?.toString().toLowerCase();
              if (status != null && status != 'disetujui') {
                continue;
              }
            }

            final raw = item['tanggal'] ?? item['tgl_terbit'];
            if (raw != null) {
              final dt = DateTime.tryParse(raw.toString())?.toLocal();
              if (dt != null) {
                // Hanya undangan mendatang (hari ini atau ke depan)
                if (dt.isAfter(todayStart.subtract(const Duration(hours: 3)))) {
                  upcoming.add(Map<String, dynamic>.from(item));
                }
              }
            }
          }
        }

        // Sort upcoming ascending (soonest event first)
        upcoming.sort((a, b) {
          final da = DateTime.tryParse(a['tanggal']?.toString() ?? '') ??
              DateTime(2099);
          final db = DateTime.tryParse(b['tanggal']?.toString() ?? '') ??
              DateTime(2099);
          return da.compareTo(db);
        });

        if (mounted) {
          setState(() {
            _upcomingUndangan = upcoming;
          });
        }
      }
    } catch (e) {
      debugPrint("Error fetching upcoming undangan: $e");
    }
  }

  Future<void> _getAssignedTindakLanjut() async {
    try {
      final nik = box.read('sub');
      if (nik == null) return;
      var res =
          await Api().getData('/undangan/tindak-lanjut/saya?status=active');
      if (res.statusCode == 200) {
        var body = json.decode(res.body);
        List rawList = body['data'] ?? [];
        List<Map<String, dynamic>> items =
            rawList.map((e) => Map<String, dynamic>.from(e)).where((item) {
          final pct =
              int.tryParse(item['progress_percent']?.toString() ?? '0') ?? 0;
          final status = item['status']?.toString().toLowerCase();
          return pct < 100 &&
              status != 'selesai' &&
              status != 'completed' &&
              status != 'dibatalkan';
        }).toList();

        if (mounted) {
          setState(() {
            _assignedTindakLanjut = items;
          });
        }
      }
    } catch (e) {
      debugPrint("Error fetching tindak lanjut: $e");
    }
  }

  Future<void> _getPendingPjSurat() async {
    try {
      final nik = box.read('sub');
      var url = '/surat/internal/approval-pj?limit=10';
      if (nik != null && nik.toString().isNotEmpty) {
        url += '&nik=$nik';
      }
      var res = await Api().getData(url);
      if (res.statusCode == 200) {
        var body = json.decode(res.body);
        var data = body['data'];
        List items = [];
        if (data is Map && data['data'] is List) {
          items = data['data'];
        } else if (data is List) {
          items = data;
        }
        if (mounted) {
          setState(() {
            _pendingPjSurat =
                items.map((e) => Map<String, dynamic>.from(e)).toList();
          });
        }
      }
    } catch (e) {
      debugPrint("Error fetching pending PJ surat in home: $e");
    }
  }

  Future<void> _getPendingMutuUnits() async {
    try {
      final now = DateTime.now();
      final isEndOfMonth = now.day >= 25;

      // Ambil unit bulan berjalan dan hingga 3 bulan ke belakang secara paralel (November, Oktober, September, Agustus)
      final List<Future<List<InmutUnitItem>>> futures = [];
      for (int i = 0; i < 4; i++) {
        final d = DateTime(now.year, now.month - i, 1);
        futures.add(MutuApi.getMyUnits(bulan: d.month, tahun: d.year));
      }

      final results = await Future.wait(futures);
      final combined = results.expand((list) => list).toList();

      final pending = combined.where((u) {
        if (u.isValidator) {
          // Tampilkan jika ada indikator yang belum divalidasi atau belum dianalisa
          return u.submissionStatus == 'requested' ||
              u.pendingIndicators > 0 ||
              u.pendingAnalyses > 0;
        }
        if (u.isPic) {
          final isPastMonth = (u.tahun < now.year) ||
              (u.tahun == now.year && u.bulan < now.month);
          return u.submissionStatus == 'revision' ||
              u.canRequest ||
              (isPastMonth && u.unfilledIndicators > 0) ||
              (isEndOfMonth && u.unfilledIndicators > 0);
        }
        return false;
      }).toList();

      // Pastikan unik per unit, tahun, dan bulan
      final seen = <String>{};
      final uniquePending = <InmutUnitItem>[];
      for (final u in pending) {
        final key = '${u.depId}_${u.tahun}_${u.bulan}';
        if (seen.add(key)) {
          uniquePending.add(u);
        }
      }

      if (mounted) {
        setState(() {
          _pendingMutuUnits = uniquePending;
        });
      }
    } catch (e) {
      debugPrint("Error fetching pending mutu units: $e");
    }
  }

  Future<void> _getPendingApprovalCuti() async {
    try {
      final nik = box.read('sub');
      if (nik == null) return;
      final year = DateTime.now().year;
      final res = await Api().getData("/pegawai/$nik/cuti/approval?year=$year");
      if (res.statusCode == 200) {
        final body = json.decode(res.body);
        final list = body['data'] ?? [];
        if (list is List) {
          // Status '0' = Menunggu persetujuan
          final pending = list.where((item) {
            final st = (item['status'] ?? item['status_cuti']).toString();
            return st == '0';
          }).toList();
          if (mounted) {
            setState(() {
              _pendingApprovalCuti =
                  pending.map((e) => Map<String, dynamic>.from(e)).toList();
            });
          }
        }
      }
    } catch (e) {
      debugPrint("Error fetching pending approval cuti: $e");
    }
  }

  Future<void> _getPendingApprovalLembur() async {
    try {
      // 1. Cek apakah user memiliki hak akses menu Approval Lembur
      final hasLemburAccess = _menus.any((m) {
        final name = (m['name'] ?? m['nama'] ?? m['menu'] ?? '')
            .toString()
            .toLowerCase();
        final title = (m['title'] ?? m['judul'] ?? '').toString().toLowerCase();
        final url = (m['url'] ?? m['route'] ?? '').toString().toLowerCase();
        return name == 'menu_approval_lembur' ||
            title.contains('approval lembur') ||
            url.contains('approval_lembur') ||
            url.contains('approval-lembur');
      });

      if (!hasLemburAccess) {
        if (mounted) {
          setState(() {
            _pendingApprovalLembur = [];
          });
        }
        return;
      }

      // 2. Backend scopes by rsia_mapping_jabatan / fallback unit / all for SDI ('-')
      final userDept = _bio['departemen']?.toString();
      final now = DateTime.now();

      final String url =
          "/sdi/lembur/approval?limit=20&status=PENGAJUAN&month=${now.month}&year=${now.year}";

      final res = await Api().getData(url);
      if (res.statusCode == 200) {
        final body = json.decode(res.body);
        final list = body['data']?['data'] ?? body['data'] ?? [];
        final bool isSdi = body['is_sdi'] == true;
        final List<String> allowedDepts =
            (body['authorized_departments'] is List)
                ? (body['authorized_departments'] as List)
                    .map((d) => d['dep_id']?.toString() ?? '')
                    .where((id) => id.isNotEmpty)
                    .toList()
                : [];
        final bool hasDm5Scope =
            userDept == 'DM5' || allowedDepts.contains('DM5');

        if (list is List) {
          // 3. Filter ketat: sesuai authorized_departments / unit sendiri + pengecualian DM5 (Eni Rusmawati)
          final filtered = list.where((item) {
            if (isSdi ||
                userDept == null ||
                userDept == '-' ||
                userDept.isEmpty) return true;
            final empDept = item['pegawai']?['departemen']?.toString();
            final empNik = item['pegawai']?['nik']?.toString();
            if (empNik == '2.401.0502') return hasDm5Scope;
            if (allowedDepts.isNotEmpty) return allowedDepts.contains(empDept);
            return empDept == userDept;
          }).toList();

          if (mounted) {
            setState(() {
              _pendingApprovalLembur =
                  filtered.map((e) => Map<String, dynamic>.from(e)).toList();
            });
          }
        }
      }
    } catch (e) {
      debugPrint("Error fetching pending approval lembur: $e");
    }
  }

  Future<void> _getUnclosedHelpdesk() async {
    try {
      var res = await Api().getData('/helpdesk/tiket/unclosed');
      if (res.statusCode == 200) {
        final body = json.decode(res.body);
        final list = body['data'] ?? [];
        if (list is List && mounted) {
          setState(() {
            _unclosedHelpdesk =
                list.map((e) => Map<String, dynamic>.from(e)).toList();
          });
        }
      }
    } catch (e) {
      debugPrint("Error fetching unclosed helpdesk: $e");
    }
  }

  void _autoSelectMadingKey() {
    if (_upcomingUndangan.isNotEmpty) {
      _selectedMadingKey = 'undangan';
    } else if (_assignedTindakLanjut.isNotEmpty) {
      _selectedMadingKey = 'rtl';
    } else if (_pendingMutuUnits.isNotEmpty) {
      _selectedMadingKey = 'mutu';
    } else if (_unclosedHelpdesk.isNotEmpty) {
      _selectedMadingKey = 'helpdesk';
    } else if (_pendingPjSurat.isNotEmpty) {
      _selectedMadingKey = 'surat';
    } else if (_pendingApprovalCuti.isNotEmpty) {
      _selectedMadingKey = 'cuti';
    } else if (_pendingApprovalLembur.isNotEmpty) {
      _selectedMadingKey = 'lembur';
    } else {
      _selectedMadingKey = 'undangan';
    }
  }

  String _getGreeting() {
    var hour = DateTime.now().hour;
    if (hour < 12) return 'Selamat Pagi';
    if (hour < 15) return 'Selamat Siang';
    if (hour < 18) return 'Selamat Sore';
    return 'Selamat Malam';
  }

  String _getTimeString() {
    if (_rekapPresensi.isEmpty) return "--:--";
    return _rekapPresensi['jam_masuk']?.toString() ?? "--:--";
  }

  Widget _buildTopSection() {
    return ClipRRect(
      borderRadius: const BorderRadius.only(
        bottomLeft: Radius.circular(40),
        bottomRight: Radius.circular(40),
      ),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              primaryColor,
              primaryColor.withBlue(210).withGreen(180), // Slightly deeper cyan
            ],
          ),
        ),
        child: Stack(
          children: [
            const Positioned.fill(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: _AnimatedHeaderBackdrop(),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.only(
                top: MediaQuery.of(context).padding.top + 15,
                left: 20,
                right: 20,
                bottom: 60, // Deeper padding for deeper curve
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.2),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.access_time_filled_rounded,
                                color: Colors.white.withOpacity(0.9),
                                size: 14,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                DateFormat("EEEE, d MMM yyyy • HH:mm", "id_ID")
                                    .format(_now),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8), // Reduced from 12
                        Text(
                          _getGreeting(),
                          style: TextStyle(
                            color: Colors.white.withOpacity(0.85),
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2), // Reduced from 4
                        Text(
                          _bio['nama']?.toString() ?? "Pegawai",
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: MediaQuery.of(context).size.width *
                                0.045, // Slightly smaller
                            fontWeight: FontWeight.bold,
                          ),
                          maxLines: 1, // Restrict to 1 line for space
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2), // Reduced from 4
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.15),
                            borderRadius: BorderRadius.circular(15),
                          ),
                          child: Text(
                            _bio['nik']?.toString() ?? "-",
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Stack(
                    alignment: Alignment.bottomCenter,
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2.5),
                        ),
                        child: Container(
                          width: 70,
                          height: 70,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white.withOpacity(0.2),
                            image: _bio['photo'] != null
                                ? DecorationImage(
                                    image: CachedNetworkImageProvider(
                                        photoUrl + _bio['photo'].toString()),
                                    fit: BoxFit.cover,
                                    alignment: Alignment.topCenter,
                                  )
                                : null,
                          ),
                          child: _bio['photo'] == null
                              ? const Icon(Icons.person,
                                  color: Colors.white, size: 35)
                              : null,
                        ),
                      ),
                      Positioned(
                        top: -2,
                        right:
                            -2, // Intersects the circular border at the top-right
                        child: GestureDetector(
                          onTap: () async {
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => const MoodCheckinScreen()),
                            );
                            _getMoodStatus();
                          },
                          child: Container(
                            padding: const EdgeInsets.all(5),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withOpacity(0.15),
                                  blurRadius: 4,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            child: Text(
                              _moodDone && _todayMood != null
                                  ? _moodOptions.firstWhere(
                                      (o) => o['value'] == _todayMood,
                                      orElse: () => {'emoji': '😶'},
                                    )['emoji']
                                  : '😶', // Blank emoticon placeholder
                              style: const TextStyle(fontSize: 15),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAttendanceStatus() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Transform.translate(
        offset: const Offset(0, -35), // Overlap upwards into header
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.04),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
            border: Border.all(color: primaryColor.withOpacity(0.08), width: 1),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // ── Baris 1: Presensi (Horizontal) ──
              _hasDpjpAccess
                  ? _buildDpjpAttendanceRow()
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        // Sisi Kiri: Icon + Shift & Jam
                        Expanded(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color: primaryColor.withOpacity(0.08),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(Icons.calendar_today_rounded,
                                    color: primaryColor, size: 13),
                              ),
                              const SizedBox(width: 7),
                              Flexible(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      _jadwal['shift']?.toString() ??
                                          "Libur / Kosong",
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                          color: Colors.black87),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    if (_jadwal['shift'] != null)
                                      Container(
                                        margin: const EdgeInsets.only(top: 2),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 1.5),
                                        decoration: BoxDecoration(
                                          color: bgColor,
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          "${(_jadwal['jam_masuk']?.toString() ?? '00:00').split(':').take(2).join(':')} - ${(_jadwal['jam_pulang']?.toString() ?? '00:00').split(':').take(2).join(':')}",
                                          style: TextStyle(
                                              color: primaryColor,
                                              fontWeight: FontWeight.w600,
                                              fontSize: 9.5),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),

                        // Sisi Kanan: Check In & Check Out
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Masuk
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(4),
                                  decoration: BoxDecoration(
                                    color: Colors.green.withOpacity(0.1),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(Icons.login_rounded,
                                      size: 12, color: Colors.green),
                                ),
                                const SizedBox(width: 4),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text("Masuk",
                                        style: TextStyle(
                                            fontSize: 9,
                                            fontWeight: FontWeight.w500,
                                            color: Colors.grey[500])),
                                    Text(
                                      _getTimeString(),
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12.5,
                                          color: Colors.black87),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            Container(
                              width: 1,
                              height: 20,
                              margin: const EdgeInsets.symmetric(horizontal: 8),
                              color: Colors.grey[200],
                            ),
                            // Pulang
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(4),
                                  decoration: BoxDecoration(
                                    color: Colors.orange.withOpacity(0.1),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(Icons.logout_rounded,
                                      size: 12, color: Colors.orange),
                                ),
                                const SizedBox(width: 4),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text("Pulang",
                                        style: TextStyle(
                                            fontSize: 9,
                                            fontWeight: FontWeight.w500,
                                            color: Colors.grey[500])),
                                    Text(
                                      _rekapPresensi['jam_pulang'] ?? "--:--",
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12.5,
                                          color: Colors.black87),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),

              // ── Pembatas Halus ──
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Divider(
                  height: 1,
                  thickness: 0.8,
                  color: Colors.grey[100],
                ),
              ),

              // ── Baris 2: Kebugaran (Horizontal) ──
              const CardHealthWidget(embedded: true),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDpjpAttendanceRow() {
    final String nextAction =
        _dpjpStatus['next_action']?.toString() ?? 'check_in';
    final bool isActive = nextAction == 'check_out';
    final bool isStale = _dpjpStatus['is_stale_session'] == true;
    final Map<String, dynamic>? activeSession =
        _dpjpStatus['active_session'] is Map
            ? Map<String, dynamic>.from(_dpjpStatus['active_session'] as Map)
            : null;
    final List todaySessions = (_dpjpStatus['today_sessions'] as List?) ?? [];
    final List todaySchedules = (_dpjpStatus['today_schedules'] as List?) ?? [];

    // Judul sisi kiri
    if (_dpjpStatus.isEmpty && !_dpjpFetchTriggered) {
      _dpjpFetchTriggered = true;
      Future.microtask(_getDpjpStatus);
    }

    final String suggestedShift =
        _dpjpStatus['suggested_shift']?.toString() ?? '';
    String leftTitle = suggestedShift.isNotEmpty
        ? "Shift $suggestedShift"
        : "Presensi Hari Ini";
    if (isStale) {
      leftTitle = "Sesi Belum Tutup";
    } else if (isActive && activeSession != null) {
      leftTitle = "Sesi ${activeSession['shift'] ?? 'Aktif'}";
    } else if (todaySchedules.isNotEmpty) {
      leftTitle = todaySchedules.length == 1
          ? (todaySchedules.first['nm_poli']?.toString() ?? "Jadwal Poli")
          : "${todaySchedules.length} Jadwal Poli";
    }

    // Pill subtitle sisi kiri
    String leftPill = "Siap Check-In";
    Color pillBg = primaryColor.withOpacity(0.1);
    Color pillFg = primaryColor;

    if (isStale) {
      leftPill = "Perlu Check-Out";
      pillBg = Colors.amber.shade50;
      pillFg = Colors.amber.shade800;
    } else if (isActive && activeSession != null) {
      final int mins = (activeSession['elapsed_minutes'] as num?)?.toInt() ?? 0;
      final int h = mins ~/ 60;
      final int m = mins % 60;
      leftPill = h > 0 ? "Berjalan ${h}j ${m}m" : "Berjalan ${m}m";
      pillBg = Colors.teal.shade50;
      pillFg = Colors.teal.shade700;
    } else if (todaySchedules.isNotEmpty) {
      final first = todaySchedules.first;
      final String mulai = (first['jam_mulai']?.toString() ?? '');
      final String selesai = (first['jam_selesai']?.toString() ?? '');
      final String mShort = mulai.length >= 5 ? mulai.substring(0, 5) : mulai;
      final String sShort =
          selesai.length >= 5 ? selesai.substring(0, 5) : selesai;
      leftPill = todaySchedules.length == 1
          ? "$mShort - $sShort"
          : "$mShort · ${todaySessions.length} sesi";
      pillBg = bgColor;
      pillFg = primaryColor;
    } else if (todaySessions.isNotEmpty) {
      leftPill = "${todaySessions.length} Sesi Selesai";
      pillBg = Colors.green.shade50;
      pillFg = Colors.green.shade700;
    }

    // Jam Masuk & Pulang sisi kanan
    String jamMasuk = "--:--";
    String jamPulang = "--:--";
    if (isActive && activeSession != null) {
      jamMasuk = activeSession['jam_masuk']?.toString() ?? "--:--";
      jamPulang = "--:--";
    } else if (todaySessions.isNotEmpty) {
      jamMasuk = todaySessions.first['jam_masuk']?.toString() ?? "--:--";
      jamPulang = todaySessions.last['jam_pulang']?.toString() ?? "--:--";
    }

    final Color iconBg = isStale
        ? Colors.amber.withOpacity(0.14)
        : (isActive
            ? Colors.teal.withOpacity(0.12)
            : primaryColor.withOpacity(0.08));
    final Color iconFg = isStale
        ? Colors.amber.shade800
        : (isActive ? Colors.teal.shade700 : primaryColor);

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const PresensiDokterDpjpScreen(),
          ),
        ).then((_) => _getDpjpStatus());
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // Sisi Kiri: Icon + Judul DPJP & Pill Status/Jadwal
            Expanded(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: iconBg,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      isActive
                          ? Icons.timelapse_rounded
                          : Icons.medical_services_rounded,
                      color: iconFg,
                      size: 13,
                    ),
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          leftTitle,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: isStale
                                ? Colors.amber.shade900
                                : Colors.black87,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: pillBg,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  leftPill,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: pillFg,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 9.5,
                                  ),
                                ),
                              ),
                            ),
                            if (todaySessions.length > 1) ...[
                              const SizedBox(width: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 5, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: Colors.teal.shade50,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  "${todaySessions.length}x",
                                  style: TextStyle(
                                    color: Colors.teal.shade700,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 9,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Sisi Kanan: Masuk & Pulang + Chevron
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Colors.green.withOpacity(0.1),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.login_rounded,
                          size: 12, color: Colors.green),
                    ),
                    const SizedBox(width: 4),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text("Masuk",
                            style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w500,
                                color: Colors.grey[500])),
                        Text(
                          jamMasuk,
                          style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12.5,
                              color: Colors.black87),
                        ),
                      ],
                    ),
                  ],
                ),
                Container(
                  width: 1,
                  height: 20,
                  margin: const EdgeInsets.symmetric(horizontal: 7),
                  color: Colors.grey[200],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Colors.orange.withOpacity(0.1),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.logout_rounded,
                          size: 12, color: Colors.orange),
                    ),
                    const SizedBox(width: 4),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text("Pulang",
                            style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w500,
                                color: Colors.grey[500])),
                        Text(
                          jamPulang,
                          style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12.5,
                              color: Colors.black87),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(width: 2),
                Icon(Icons.chevron_right_rounded,
                    size: 16, color: Colors.grey[400]),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static const List<Color> _paletteColors = [
    Color(0xFF2563EB), // Blue
    Color(0xFFEA580C), // Orange
    Color(0xFF7C3AED), // Purple
    Color(0xFF0D9488), // Teal
    Color(0xFFE11D48), // Rose
    Color(0xFF4F46E5), // Indigo
    Color(0xFFD97706), // Amber
    Color(0xFF0891B2), // Cyan
    Color(0xFF16A34A), // Green
    Color(0xFFDC2626), // Red
    Color(0xFF0284C7), // Sky
    Color(0xFF9333EA), // Violet
    Color(0xFF64748B), // Slate
  ];

  Color _getMenuItemColor(Map item) {
    final name = (item['nama_menu'] ?? '').toString();
    return _paletteColors[name.hashCode.abs() % _paletteColors.length];
  }

  String _getMenuIdentifier(Map item) {
    if (item['id_menu'] != null) return item['id_menu'].toString();
    if (item['route'] != null && item['route'].toString().trim().isNotEmpty) {
      return item['route'].toString().trim();
    }
    return (item['nama_menu'] ?? '').toString().trim();
  }

  List<Map> _getAllMenusWithFallback() {
    final list = <Map>[];
    for (var m in _menus) {
      if (m is Map) list.add(Map<String, dynamic>.from(m));
    }
    return list;
  }

  void _loadFavorites() {
    final stored = box.read('favorite_menus');
    if (stored != null && stored is List && stored.isNotEmpty) {
      _favoriteKeys = List<String>.from(stored.map((e) => e.toString()));
    } else {
      // Default: 4 daily routine keywords, auto-filled with other owned menus if < 4
      final defaultKeywords = ['presensi', 'jadwal', 'cuti', 'lembur'];
      final secondaryKeywords = [
        'jaspel',
        'kebugaran',
        'undangan',
        'dashboard',
        'helpdesk',
        'berkas',
        'ebook',
        'e-book',
        'dokumen',
      ];
      List<String> defaults = [];
      final allAvailable = _getAllMenusWithFallback();

      void pickByKeywords(List<String> keywords) {
        for (var kw in keywords) {
          if (defaults.length >= 4) break;
          for (var raw in allAvailable) {
            String name = (raw['nama_menu'] ?? '').toString().toLowerCase();
            String route = (raw['route'] ?? '').toString().toLowerCase();
            if (name.contains(kw) || route.contains(kw)) {
              String key = _getMenuIdentifier(raw);
              if (!defaults.contains(key)) {
                defaults.add(key);
                break;
              }
            }
          }
        }
      }

      pickByKeywords(defaultKeywords);
      if (defaults.length < 4) {
        pickByKeywords(secondaryKeywords);
      }
      if (defaults.length < 4) {
        for (var raw in allAvailable) {
          if (defaults.length >= 4) break;
          String key = _getMenuIdentifier(raw);
          if (!defaults.contains(key)) {
            defaults.add(key);
          }
        }
      }
      _favoriteKeys = defaults;
    }
  }

  List<Map> _getFavoriteMenuItems() {
    List<Map> favs = [];
    final allAvailable = _getAllMenusWithFallback();
    for (var key in _favoriteKeys) {
      for (var m in allAvailable) {
        if (_getMenuIdentifier(m) == key) {
          favs.add(m);
          break;
        }
      }
    }
    return favs;
  }

  List<_MenuCategory> _getCategorizedMenus() {
    final categories = [
      _MenuCategory(
        title: "Kepegawaian & Rutinitas",
        icon: Icons.badge_rounded,
        themeColor: const Color(0xFF0284C7),
        keywords: [
          'presensi',
          'jadwal',
          'cuti',
          'lembur',
          'tukar',
          'kebugaran',
          'wellness',
          'shift',
          'jaspel'
        ],
      ),
      _MenuCategory(
        title: "Dokumen & Berkas",
        icon: Icons.folder_shared_rounded,
        themeColor: const Color(0xFFEA580C),
        keywords: [
          'berkas',
          'dokumen',
          'surat',
          'undangan',
          'e-book',
          'ebook',
          'jurnal',
          'file'
        ],
      ),
      _MenuCategory(
        title: "Mutu & Pengembangan",
        icon: Icons.verified_user_rounded,
        themeColor: const Color(0xFF7C3AED),
        keywords: [
          'ikp',
          'akreditasi',
          'sertifikasi',
          'e-learning',
          'pelatihan',
          'diklat',
          'mutu'
        ],
      ),
      _MenuCategory(
        title: "Layanan & Fasilitas",
        icon: Icons.local_hospital_rounded,
        themeColor: const Color(0xFF0D9488),
        keywords: [
          'dashboard',
          'kamar',
          'helpdesk',
          'pasien',
          'bed',
          'penyakit',
          'inventaris',
          'perbaikan',
          'service',
          'kantin',
          'makan'
        ],
      ),
      _MenuCategory(
        title: "Ruang Rehat & Mini Games",
        icon: Icons.sports_esports_rounded,
        themeColor: const Color(0xFF00A896),
        keywords: [
          'emergency_rush',
          'ambulans',
          'tts',
          'game',
          'arcade',
          'rehat',
          'hiburan',
          'gesit',
          'virus_buster',
          'super_doctor',
          'dokter',
          'virus',
          'baby_bath',
          'mandi_bayi',
          'baby_spa',
          'bayi'
        ],
      ),
    ];

    final allAvailable = _getAllMenusWithFallback();
    final kepegawaian = categories[0];
    final dokumen = categories[1];
    final mutu = categories[2];
    final layanan = categories[3];
    final miniGames = categories[4];

    for (var item in allAvailable) {
      final name = (item['nama_menu'] ?? '').toString().toLowerCase();
      final route = (item['route'] ?? '').toString().toLowerCase();

      if (miniGames.keywords
          .any((kw) => name.contains(kw) || route.contains(kw))) {
        miniGames.items.add(item);
      } else if (kepegawaian.keywords
          .any((kw) => name.contains(kw) || route.contains(kw))) {
        kepegawaian.items.add(item);
      } else if (dokumen.keywords
          .any((kw) => name.contains(kw) || route.contains(kw))) {
        dokumen.items.add(item);
      } else if (mutu.keywords
          .any((kw) => name.contains(kw) || route.contains(kw))) {
        mutu.items.add(item);
      } else {
        layanan.items.add(item);
      }
    }

    return categories.where((cat) => cat.items.isNotEmpty).toList();
  }

  void _onMenuTap(Map item, Color themeColor) {
    bool isDisabled = item['disabled'] == true;
    bool hasChildren =
        item['children'] != null && (item['children'] as List).isNotEmpty;

    if (isDisabled) {
      Msg.warning(context, featureNotAvailableMsg);
    } else if (hasChildren) {
      _showSubMenuSheet(item, themeColor);
    } else {
      String routeKey = item['route']?.toString() ?? "";
      Widget? target = MenuNavigator.getWidget(routeKey);
      if (target != null) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (context) => target),
        );
      } else {
        Msg.warning(context, featureNotAvailableMsg);
      }
    }
  }

  Widget _buildMenuItem(Map item, Color themeColor) {
    bool isDisabled = item['disabled'] == true;
    bool hasChildren =
        item['children'] != null && (item['children'] as List).isNotEmpty;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _onMenuTap(item, themeColor),
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.start,
            children: [
              // Icon Squircle Box
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      color: isDisabled
                          ? Colors.grey[100]
                          : themeColor.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Center(
                      child: IconMapper.buildIcon(
                        item['icon']?.toString() ?? "",
                        routeKey: item['route']?.toString(),
                        size: 25,
                        color: isDisabled ? Colors.grey[400] : themeColor,
                      ),
                    ),
                  ),
                  // Submenu Indicator Badge (Mini Chevron)
                  if (hasChildren && !isDisabled)
                    Positioned(
                      right: -3,
                      bottom: -3,
                      child: Container(
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(
                          color: themeColor,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 1.5),
                          boxShadow: [
                            BoxShadow(
                              color: themeColor.withOpacity(0.3),
                              blurRadius: 4,
                              offset: const Offset(0, 1),
                            ),
                          ],
                        ),
                        child: const Center(
                          child: Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 12,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              // Menu Title Label
              Text(
                item['nama_menu'].toString(),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color:
                      isDisabled ? Colors.grey[400] : const Color(0xFF1E293B),
                  height: 1.15,
                  letterSpacing: -0.2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMenuGridSection(List<Map> items) {
    return GridView.builder(
      itemCount: items.length,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 14),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        childAspectRatio: 0.88,
        mainAxisSpacing: 10,
        crossAxisSpacing: 4,
      ),
      itemBuilder: (context, index) {
        final item = items[index];
        final themeColor = _getMenuItemColor(item);
        return _buildMenuItem(item, themeColor);
      },
    );
  }

  Widget _buildPendingPjApprovalCard() {
    final count = _pendingPjSurat.length;
    final firstItem = _pendingPjSurat.first;
    final perihal =
        firstItem['perihal']?.toString() ?? 'Pengajuan Surat Internal';
    final tglRaw = firstItem['tgl_terbit']?.toString() ?? '';
    String tglFormatted = '';
    if (tglRaw.isNotEmpty) {
      try {
        final dt = DateTime.parse(tglRaw);
        tglFormatted = DateFormat('d MMM yyyy', 'id_ID').format(dt);
      } catch (_) {
        tglFormatted = tglRaw;
      }
    }

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFFDE68A), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFD97706).withOpacity(0.08),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => const SuratInternalScreen(
                  initialFilterOnlyMyApproval: true,
                ),
              ),
            ).then((_) {
              _getPendingPjSurat();
            });
          },
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF59E0B),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.assignment_late_rounded,
                        color: Colors.white,
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            "Persetujuan Penanggung Jawab",
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF92400E),
                            ),
                          ),
                          Text(
                            "$count pengajuan memerlukan persetujuan Anda",
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFFB45309),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF59E0B),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            "Tinjau",
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                          SizedBox(width: 2),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 14,
                            color: Colors.white,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.9),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: const Color(0xFFFDE68A).withOpacity(0.8),
                      width: 0.8,
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          perihal,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF1F2937),
                          ),
                        ),
                      ),
                      if (tglFormatted.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Text(
                          tglFormatted,
                          style: const TextStyle(
                            fontSize: 10,
                            color: Color(0xFF6B7280),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMadingBoardSection() {
    final allMemos = [
      MadingMemoItem(
        key: 'undangan',
        title: 'Undangan',
        count: _upcomingUndangan.length,
        pinColor: const Color(0xFF0284C7),
        paperColor: const Color(0xFFF0F9FF),
        inkColor: const Color(0xFF0369A1),
        icon: Icons.mark_email_unread_outlined,
        rotation: -0.04,
        pinXOffset: 24.0,
        seed: 0,
      ),
      MadingMemoItem(
        key: 'rtl',
        title: 'Tindak Lanjut',
        count: _assignedTindakLanjut.length,
        pinColor: const Color(0xFFD97706),
        paperColor: const Color(0xFFFFFBEB),
        inkColor: const Color(0xFF92400E),
        icon: Icons.assignment_turned_in_outlined,
        rotation: 0.035,
        pinXOffset: 52.0,
        seed: 1,
      ),
      MadingMemoItem(
        key: 'mutu',
        title: 'Indikator Mutu',
        count: _pendingMutuUnits.length,
        pinColor: const Color(0xFF0D9488),
        paperColor: const Color(0xFFF0FDFA),
        inkColor: const Color(0xFF115E59),
        icon: Icons.analytics_outlined,
        rotation: -0.03,
        pinXOffset: 36.0,
        seed: 2,
      ),
      MadingMemoItem(
        key: 'surat',
        title: 'Surat PJ',
        count: _pendingPjSurat.length,
        pinColor: const Color(0xFF7C3AED),
        paperColor: const Color(0xFFF5F3FF),
        inkColor: const Color(0xFF5B21B6),
        icon: Icons.approval_rounded,
        rotation: 0.04,
        pinXOffset: 26.0,
        seed: 3,
      ),
      MadingMemoItem(
        key: 'cuti',
        title: 'Appr. Cuti',
        count: _pendingApprovalCuti.length,
        pinColor: const Color(0xFF2563EB),
        paperColor: const Color(0xFFEFF6FF),
        inkColor: const Color(0xFF1E40AF),
        icon: Icons.beach_access_rounded,
        rotation: -0.035,
        pinXOffset: 48.0,
        seed: 4,
      ),
      MadingMemoItem(
        key: 'lembur',
        title: 'Appr. Lembur',
        count: _pendingApprovalLembur.length,
        pinColor: const Color(0xFFEA580C),
        paperColor: const Color(0xFFFFF7ED),
        inkColor: const Color(0xFF9A3412),
        icon: Icons.more_time_rounded,
        rotation: 0.03,
        pinXOffset: 20.0,
        seed: 5,
      ),
      MadingMemoItem(
        key: 'helpdesk',
        title: 'Helpdesk',
        count: _unclosedHelpdesk.length,
        pinColor: const Color(0xFFEF4444),
        paperColor: const Color(0xFFFEF2F2),
        inkColor: const Color(0xFFB91C1C),
        icon: Icons.support_agent_rounded,
        rotation: -0.025,
        pinXOffset: 34.0,
        seed: 6,
      ),
    ];

    // HANYA tampilkan memo yang memiliki data (count > 0)
    final memos = allMemos.where((m) => m.count > 0).toList();

    // Jika semua kosong, mading tidak memakan ruang sama sekali
    if (memos.isEmpty) {
      return const SizedBox.shrink();
    }

    // Pastikan key yang aktif valid berada di dalam memo yang tersedia
    final activeKey = memos.any((m) => m.key == _selectedMadingKey)
        ? _selectedMadingKey
        : memos.first.key;

    return CardMadingBoard(
      memos: memos,
      selectedKey: activeKey,
      onSelectMemo: (key) {
        setState(() {
          _selectedMadingKey = key;
        });
      },
      activeCard: _buildActiveMadingCard(),
    );
  }

  Widget _buildActiveMadingCard() {
    switch (_selectedMadingKey) {
      case 'undangan':
        if (_upcomingUndangan.isEmpty) {
          return _buildEmptyMadingDetail("Tidak ada agenda atau undangan baru.",
              Icons.mail_outline_rounded);
        }
        return CardUndanganTicket(
          key: const ValueKey('mading_undangan'),
          items: _upcomingUndangan,
        );
      case 'rtl':
        if (_assignedTindakLanjut.isEmpty) {
          return _buildEmptyMadingDetail("Tidak ada tindak lanjut rapat aktif.",
              Icons.assignment_turned_in_outlined);
        }
        return CardTindakLanjutTicket(
          key: const ValueKey('mading_rtl'),
          items: _assignedTindakLanjut,
          onRefresh: _getAssignedTindakLanjut,
        );
      case 'mutu':
        if (_pendingMutuUnits.isEmpty) {
          return _buildEmptyMadingDetail(
              "Semua indikator mutu telah divalidasi.",
              Icons.analytics_outlined);
        }
        return CardMutuTicket(
          key: const ValueKey('mading_mutu'),
          items: _pendingMutuUnits,
          onRefresh: _getPendingMutuUnits,
        );
      case 'surat':
        if (_pendingPjSurat.isEmpty) {
          return _buildEmptyMadingDetail(
              "Tidak ada surat menunggu persetujuan PJ.",
              Icons.approval_rounded);
        }
        return KeyedSubtree(
          key: const ValueKey('mading_surat'),
          child: _buildPendingPjApprovalCard(),
        );
      case 'cuti':
        if (_pendingApprovalCuti.isEmpty) {
          return _buildEmptyMadingDetail(
              "Tidak ada pengajuan cuti yang menunggu persetujuan.",
              Icons.beach_access_rounded);
        }
        return KeyedSubtree(
          key: const ValueKey('mading_cuti'),
          child: _buildPendingCutiCard(),
        );
      case 'lembur':
        if (_pendingApprovalLembur.isEmpty) {
          return _buildEmptyMadingDetail(
              "Tidak ada pengajuan lembur yang menunggu persetujuan.",
              Icons.more_time_rounded);
        }
        return KeyedSubtree(
          key: const ValueKey('mading_lembur'),
          child: _buildPendingLemburCard(),
        );
      case 'helpdesk':
        if (_unclosedHelpdesk.isEmpty) {
          return _buildEmptyMadingDetail(
              "Tidak ada tiket helpdesk yang menunggu penanganan.",
              Icons.support_agent_rounded);
        }
        return CardHelpdeskTicket(
          key: const ValueKey('mading_helpdesk'),
          items: _unclosedHelpdesk,
          onRefresh: _getUnclosedHelpdesk,
        );
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildPendingCutiCard() {
    final count = _pendingApprovalCuti.length;
    final firstItem = _pendingApprovalCuti.first;
    final nama = firstItem['nama']?.toString() ?? 'Staf';
    final jenis = firstItem['urgensi']?.toString() ??
        firstItem['jenis']?.toString() ??
        'Cuti';
    final tglMulai = firstItem['tanggal_mulai']?.toString() ?? '';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        height: 88,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.06),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ApprovalCuti()),
              ).then((_) => _getPendingApprovalCuti());
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF3E8FF),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.beach_access_rounded,
                        color: Color(0xFF8B5CF6), size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 5, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF8B5CF6)
                                      .withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: const Text(
                                  "PERSETUJUAN CUTI",
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 8.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF8B5CF6)),
                                ),
                              ),
                            ),
                            if (count > 1) ...[
                              const SizedBox(width: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 4, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF8B5CF6)
                                      .withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  "+$count",
                                  style: const TextStyle(
                                      fontSize: 8.5,
                                      color: Color(0xFF8B5CF6),
                                      fontWeight: FontWeight.w700),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          nama,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF1E293B)),
                        ),
                        Text(
                          "Pengajuan $jenis ${tglMulai.isNotEmpty ? '• $tglMulai' : ''}",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 10.5, color: Colors.grey.shade600),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text("Tinjau",
                            style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF8B5CF6))),
                        SizedBox(width: 2),
                        Icon(Icons.arrow_forward_rounded,
                            size: 10, color: Color(0xFF8B5CF6)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPendingLemburCard() {
    final count = _pendingApprovalLembur.length;
    final firstItem = _pendingApprovalLembur.first;
    final nama = firstItem['pegawai']?['nama']?.toString() ??
        firstItem['nama']?.toString() ??
        'Staf';
    final tanggal = firstItem['tanggal']?.toString() ?? '';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        height: 88,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.06),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ApprovalLemburScreen()),
              ).then((_) => _getPendingApprovalLembur());
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF7ED),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.more_time_rounded,
                        color: Color(0xFFEA580C), size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 5, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEA580C)
                                      .withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: const Text(
                                  "PERSETUJUAN LEMBUR",
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 8.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFFEA580C)),
                                ),
                              ),
                            ),
                            if (count > 1) ...[
                              const SizedBox(width: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 4, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEA580C)
                                      .withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  "+$count",
                                  style: const TextStyle(
                                      fontSize: 8.5,
                                      color: Color(0xFFEA580C),
                                      fontWeight: FontWeight.w700),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          nama,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF1E293B)),
                        ),
                        Text(
                          "Pengajuan lembur ${tanggal.isNotEmpty ? '• $tanggal' : ''}",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 10.5, color: Colors.grey.shade600),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text("Tinjau",
                            style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFFEA580C))),
                        SizedBox(width: 2),
                        Icon(Icons.arrow_forward_rounded,
                            size: 10, color: Color(0xFFEA580C)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyMadingDetail(String message, IconData icon) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        height: 72,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFE2D6C0), width: 1),
        ),
        child: Row(
          children: [
            Icon(icon, size: 24, color: Colors.grey.shade400),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                message,
                style: TextStyle(
                    fontSize: 11.5,
                    color: Colors.grey.shade600,
                    fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFavoritesCard() {
    final favItems = _getFavoriteMenuItems();

    return Container(
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 15,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header Row
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF59E0B).withOpacity(0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.star_rounded,
                    color: Color(0xFFF59E0B),
                    size: 18,
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "Menu Favorit",
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF1E293B),
                        ),
                      ),
                      Text(
                        "Pintasan menu cepat harian",
                        style: TextStyle(
                          fontSize: 10,
                          color: Color(0xFF94A3B8),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: _showEditFavoritesSheet,
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: primaryColor.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: primaryColor.withOpacity(0.2),
                          width: 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.tune_rounded,
                            size: 13,
                            color: primaryColor,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            "Atur",
                            style: TextStyle(
                              color: primaryColor,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (favItems.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
                decoration: BoxDecoration(
                  color: Colors.grey[50],
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.grey[200]!),
                ),
                child: Row(
                  children: [
                    Icon(Icons.info_outline_rounded,
                        size: 18, color: Colors.grey[400]),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        "Belum ada menu favorit. Ketuk 'Atur' untuk memilih menu cepat.",
                        style: TextStyle(fontSize: 11, color: Colors.grey[600]),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            _buildMenuGridSection(favItems),
        ],
      ),
    );
  }

  Widget _buildCategoryCard(_MenuCategory cat) {
    if (cat.items.isEmpty) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 15,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Category Header
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: cat.themeColor.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    cat.icon,
                    color: cat.themeColor,
                    size: 16,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    cat.title,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF1E293B),
                    ),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.grey[100],
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    "${cat.items.length} Menu",
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: Colors.grey[600],
                    ),
                  ),
                ),
              ],
            ),
          ),
          _buildMenuGridSection(cat.items),
        ],
      ),
    );
  }

  void _showEditFavoritesSheet() {
    List<String> tempSelected = List<String>.from(_favoriteKeys);
    final categorized = _getCategorizedMenus();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return Container(
              height: MediaQuery.of(context).size.height * 0.78,
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(28),
                  topRight: Radius.circular(28),
                ),
              ),
              child: Column(
                children: [
                  // Drag handle
                  Center(
                    child: Container(
                      margin: const EdgeInsets.only(top: 12, bottom: 8),
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey[300],
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),

                  // Header with counter
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                "Atur Menu Favorit",
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF1E293B),
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                "Pilih menu pintasan cepat (maksimal 8 menu)",
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey[600],
                                ),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: tempSelected.length >= 8
                                ? const Color(0xFFEA580C).withOpacity(0.12)
                                : primaryColor.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            "${tempSelected.length}/8 Dipilih",
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: tempSelected.length >= 8
                                  ? const Color(0xFFEA580C)
                                  : primaryColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const Divider(height: 1, thickness: 0.8),

                  // Categorized Menu Selection List
                  Expanded(
                    child: ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                      itemCount: categorized.length,
                      itemBuilder: (context, catIndex) {
                        final cat = categorized[catIndex];
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
                              child: Row(
                                children: [
                                  Icon(cat.icon,
                                      size: 15, color: cat.themeColor),
                                  const SizedBox(width: 6),
                                  Text(
                                    cat.title,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.bold,
                                      color: cat.themeColor,
                                      letterSpacing: 0.2,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            ...cat.items.map((item) {
                              final key = _getMenuIdentifier(item);
                              final isSelected = tempSelected.contains(key);
                              final itemColor = _getMenuItemColor(item);
                              final isDisabled = item['disabled'] == true;

                              return Container(
                                margin: const EdgeInsets.only(bottom: 6),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? primaryColor.withOpacity(0.04)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: isSelected
                                        ? primaryColor.withOpacity(0.35)
                                        : Colors.grey.withOpacity(0.15),
                                    width: 1,
                                  ),
                                ),
                                child: ListTile(
                                  dense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 2),
                                  leading: Container(
                                    width: 38,
                                    height: 38,
                                    decoration: BoxDecoration(
                                      color: isDisabled
                                          ? Colors.grey[100]
                                          : itemColor.withOpacity(0.1),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Center(
                                      child: IconMapper.buildIcon(
                                        item['icon']?.toString() ?? "",
                                        routeKey: item['route']?.toString(),
                                        size: 20,
                                        color: isDisabled
                                            ? Colors.grey[400]
                                            : itemColor,
                                      ),
                                    ),
                                  ),
                                  title: Text(
                                    item['nama_menu']?.toString() ?? "-",
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: isSelected
                                          ? FontWeight.bold
                                          : FontWeight.w500,
                                      color: const Color(0xFF1E293B),
                                    ),
                                  ),
                                  subtitle: item['children'] != null &&
                                          (item['children'] as List).isNotEmpty
                                      ? Text(
                                          "${(item['children'] as List).length} Submenu",
                                          style: TextStyle(
                                              fontSize: 10,
                                              color: Colors.grey[500]),
                                        )
                                      : null,
                                  trailing: AnimatedContainer(
                                    duration: const Duration(milliseconds: 200),
                                    width: 24,
                                    height: 24,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: isSelected
                                          ? primaryColor
                                          : Colors.transparent,
                                      border: Border.all(
                                        color: isSelected
                                            ? primaryColor
                                            : Colors.grey[300]!,
                                        width: 1.5,
                                      ),
                                    ),
                                    child: isSelected
                                        ? const Icon(Icons.check,
                                            size: 15, color: Colors.white)
                                        : null,
                                  ),
                                  onTap: () {
                                    setSheetState(() {
                                      if (isSelected) {
                                        tempSelected.remove(key);
                                      } else {
                                        if (tempSelected.length < 8) {
                                          tempSelected.add(key);
                                        } else {
                                          Msg.warning(context,
                                              "Maksimal 8 menu favorit");
                                        }
                                      }
                                    });
                                  },
                                ),
                              );
                            }),
                          ],
                        );
                      },
                    ),
                  ),

                  // Bottom Action Button
                  Container(
                    padding: EdgeInsets.fromLTRB(
                      20,
                      12,
                      20,
                      MediaQuery.of(context).padding.bottom + 14,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.05),
                          blurRadius: 10,
                          offset: const Offset(0, -3),
                        ),
                      ],
                    ),
                    child: SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: primaryColor,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          elevation: 0,
                        ),
                        onPressed: () {
                          box.write('favorite_menus', tempSelected);
                          setState(() {
                            _favoriteKeys = List<String>.from(tempSelected);
                          });
                          Navigator.pop(sheetContext);
                          Msg.success(
                              context, "Menu favorit berhasil disimpan");
                        },
                        child: const Text(
                          "Simpan Favorit",
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return const SkeletonHome();
    }

    final categorized = _getCategorizedMenus();

    return Scaffold(
      extendBody: true,
      backgroundColor: Colors.grey[50],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTopSection(),
          _buildAttendanceStatus(),
          Expanded(
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  top: -20,
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: RefreshIndicator(
                    onRefresh: _initialize,
                    color: primaryColor,
                    child: SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.only(
                        bottom: MediaQuery.of(context).padding.bottom + 64,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildMadingBoardSection(),
                          const SizedBox(height: 14),
                          _buildFavoritesCard(),
                          ...categorized.map((cat) => _buildCategoryCard(cat)),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showSubMenuSheet(Map parent, Color themeColor) {
    List children = parent['children'] ?? [];

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) {
        return Container(
          padding: EdgeInsets.fromLTRB(
            20,
            25,
            20,
            25 + MediaQuery.of(context).padding.bottom,
          ),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(30),
              topRight: Radius.circular(30),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: themeColor.withOpacity(0.1),
                      shape: BoxShape.circle,
                    ),
                    child: IconMapper.buildIcon(
                      parent['icon']?.toString() ?? "",
                      routeKey: parent['route']?.toString(),
                      color: themeColor,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 15),
                  Text(
                    parent['nama_menu'].toString(),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: Colors.black87,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.close, color: Colors.grey[400]),
                  ),
                ],
              ),
              const SizedBox(height: 25),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: children.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  childAspectRatio: 0.85,
                  mainAxisSpacing: 15,
                  crossAxisSpacing: 15,
                ),
                itemBuilder: (context, index) {
                  var sub = children[index];
                  bool isSubDisabled = sub['disabled'] == true;

                  return InkWell(
                    onTap: () {
                      if (isSubDisabled) {
                        Msg.warning(context, featureNotAvailableMsg);
                      } else {
                        String routeKey = sub['route']?.toString() ?? "";
                        Widget? target = MenuNavigator.getWidget(routeKey);

                        if (target != null) {
                          Navigator.push(
                            context,
                            MaterialPageRoute(builder: (context) => target),
                          );
                        } else {
                          Msg.warning(context, featureNotAvailableMsg);
                        }
                      }
                    },
                    borderRadius: BorderRadius.circular(20),
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: isSubDisabled
                                ? Colors.grey[100]
                                : themeColor.withOpacity(0.1),
                            shape: BoxShape.circle,
                          ),
                          child: IconMapper.buildIcon(
                            sub['icon']?.toString() ?? "",
                            routeKey: sub['route']?.toString(),
                            size: 24,
                            color: isSubDisabled ? Colors.grey : themeColor,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          sub['nama_menu'].toString(),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: isSubDisabled ? Colors.grey : Colors.black87,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 15),
            ],
          ),
        );
      },
    );
  }
}

class _AnimatedHeaderBackdrop extends StatefulWidget {
  const _AnimatedHeaderBackdrop();

  @override
  State<_AnimatedHeaderBackdrop> createState() =>
      _AnimatedHeaderBackdropState();
}

class _AnimatedHeaderBackdropState extends State<_AnimatedHeaderBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final List<_HeaderParticle> _particles;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 18),
    )..repeat();

    final rng = math.Random(42);
    _particles = List.generate(15, (i) {
      return _HeaderParticle(
        baseX: rng.nextDouble(),
        startY: rng.nextDouble(),
        radius: 6.0 + rng.nextDouble() * 18.0,
        speed: 1 + rng.nextInt(2), // integer cycles per 18s for seamless loop
        swayAmp: 8.0 + rng.nextDouble() * 16.0,
        swayCycles: 1 + rng.nextInt(3),
        phase: rng.nextDouble() * math.pi * 2,
        opacity: 0.06 + rng.nextDouble() * 0.12,
      );
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return CustomPaint(
          painter: _HeaderParticlePainter(
            progress: _controller.value,
            particles: _particles,
          ),
        );
      },
    );
  }
}

class _HeaderParticle {
  final double baseX;
  final double startY;
  final double radius;
  final int speed;
  final double swayAmp;
  final int swayCycles;
  final double phase;
  final double opacity;

  const _HeaderParticle({
    required this.baseX,
    required this.startY,
    required this.radius,
    required this.speed,
    required this.swayAmp,
    required this.swayCycles,
    required this.phase,
    required this.opacity,
  });
}

class _HeaderParticlePainter extends CustomPainter {
  final double progress;
  final List<_HeaderParticle> particles;

  const _HeaderParticlePainter({
    required this.progress,
    required this.particles,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    for (final p in particles) {
      // Seamless vertical loop (bottom -> top)
      final double yNorm = (p.startY - progress * p.speed) % 1.0;
      final double yPos = yNorm * (size.height + 40) - 20;
      final double sway =
          math.sin(progress * p.swayCycles * math.pi * 2 + p.phase) * p.swayAmp;
      final double xPos = p.baseX * size.width + sway;

      // Soft fade near top & bottom edges
      double edgeFade = 1.0;
      if (yNorm < 0.12) {
        edgeFade = yNorm / 0.12;
      } else if (yNorm > 0.88) {
        edgeFade = (1.0 - yNorm) / 0.12;
      }
      final double alpha = (p.opacity * edgeFade).clamp(0.0, 1.0);

      // Translucent floating bubble with subtle rim highlight
      final fillPaint = Paint()
        ..color = Colors.white.withOpacity(alpha)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(Offset(xPos, yPos), p.radius, fillPaint);

      final rimPaint = Paint()
        ..color = Colors.white.withOpacity((alpha * 1.4).clamp(0.0, 0.3))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;
      canvas.drawCircle(Offset(xPos, yPos), p.radius, rimPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _HeaderParticlePainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}
