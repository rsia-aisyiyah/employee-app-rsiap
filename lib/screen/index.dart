import 'dart:io';
import 'dart:ui';
import 'dart:convert';
import 'dart:math' as math;
import 'package:rsia_employee_app/api/request.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_storage/get_storage.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:rsia_employee_app/api/firebase_api.dart';
import 'package:rsia_employee_app/config/colors.dart';
import 'package:rsia_employee_app/config/string.dart';
import 'package:rsia_employee_app/utils/msg.dart';
import 'package:rsia_employee_app/screen/menu/cuti.dart';
import 'package:rsia_employee_app/screen/menu/e_presensi.dart';
import 'package:rsia_employee_app/screen/menu/helpdesk_form.dart';
import 'package:rsia_employee_app/screen/menu/lembur.dart';
import 'package:rsia_employee_app/screen/menu/pengajuan_jadwal.dart';
import 'package:rsia_employee_app/screen/menu/surat_eksternal/surat_eksternal_add_screen.dart';
import 'package:rsia_employee_app/screen/menu/surat_internal/surat_internal_add_screen.dart';
import 'package:rsia_employee_app/screen/menu/presensi_dokter.dart';
import 'package:rsia_employee_app/screen/menu/presensi_dokter_dpjp.dart';
import 'package:rsia_employee_app/screen/menu/lapor_ikp_form.dart';
import 'package:animations/animations.dart';

import '../config/config.dart';

class IndexScreen extends StatefulWidget {
  const IndexScreen({super.key});

  @override
  State<IndexScreen> createState() => _IndexScreenState();
}

class _IndexScreenState extends State<IndexScreen>
    with SingleTickerProviderStateMixin {
  final box = GetStorage();

  int _selectedNavbar = 0;

  late AnimationController _animationController;
  late Animation<double> _expandAnimation;
  bool _isMenuOpen = false;
  List<dynamic> _userMenus = [];
  bool _isMenuLoading = true;
  Map<String, dynamic>? _selectedSubMenu;
  String? _userPhoto;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _getBioAndSubscribeIT();
    _initializeFirebase();
    _checkForUpdate();

    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _expandAnimation = CurvedAnimation(
      parent: _animationController,
      curve: Curves.easeOutCubic,
    );

    _fetchUserMenus();
  }

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }

  void _toggleMenu() {
    setState(() {
      _isMenuOpen = !_isMenuOpen;
      if (_isMenuOpen) {
        _animationController.forward();
      } else {
        _animationController.reverse();
        _selectedSubMenu = null;
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _listenToFirebaseMessages();
  }

  Future<void> _initializeFirebase() async {
    try {
      await Firebase.initializeApp();
      await FirebaseApi().initNotif(context);
      final List<String> topics = ['sub', 'role', 'dep', 'jbtn'];
      for (var topic in topics) {
        var val = box.read(topic);
        if (val != null) {
          try {
            await FirebaseMessaging.instance.subscribeToTopic(val.toString());
          } catch (e) {
            print('⚠️ Error subscribing to topic $topic: $e');
          }
        }
      }
    } catch (e) {
      print('❌ Firebase initialization failed: $e');
    }
  }

  Future<void> _getBioAndSubscribeIT() async {
    final sub = box.read('sub');
    if (sub == null) return;

    try {
      // Fetch latest profile including department relationship (dep) from API
      var res = await Api().getData("/pegawai/$sub?include=dep");
      var body = json.decode(res.body);

      if (res.statusCode == 200 && body['data'] != null) {
        // Handle both Map and single-item List responses
        var userData = body['data'];
        if (userData is List && userData.isNotEmpty) {
          userData = userData[0];
        }

        if (userData is Map) {
          if (userData['photo'] != null && userData['photo'].toString().trim().isNotEmpty) {
            if (mounted) {
              setState(() {
                _userPhoto = userData['photo'].toString().trim();
              });
            }
          }
          // Use 'dep' relationship object instead of 'departemen' string field
          var depObj = userData['dep'];
          String deptName =
              (depObj != null ? depObj['nama'] : "").toString().toUpperCase();
          String deptCode =
              (depObj != null ? depObj['dep_id'] : "").toString().toUpperCase();

          if (deptCode.isNotEmpty && deptCode != '-') {
            box.write('dep', deptCode);
          }
          String jabatan = (userData['jbtn'] ?? "").toString().toUpperCase();
          String role =
              (box.read('role') ?? "").toString().trim().toUpperCase();

          print(
              'Checking IT Subscription from API - Dept: $deptName ($deptCode), Jbtn: $jabatan');

          bool isUserIT = deptName.contains('TEKNOLOGI') ||
              deptName.contains('SISTEM') ||
              deptCode == 'IT' ||
              deptCode == 'SIT' ||
              role == 'IT' ||
              jabatan.contains('SI DAN TI') ||
              jabatan.contains('TEKNOLOGI');

          if (isUserIT) {
            try {
              await FirebaseMessaging.instance.subscribeToTopic('it');
              print('✅ Successfully Subscribed to IT topic from API data');
            } catch (fbErr) {
              print('⚠️ Could not subscribe to IT topic: $fbErr');
            }
          } else {
            print('ℹ️ Not an IT user (via API), skipping IT topic');
          }
        }
      }
    } catch (e) {
      print('❌ Error fetching bio for IT subscription: $e');
    }
  }

  Future<void> _checkForUpdate() async {
    if (kDebugMode) {
      return;
    }

    final updateInfo = await InAppUpdate.checkForUpdate();
    if (updateInfo.updateAvailability == UpdateAvailability.updateAvailable) {
      if (updateInfo.immediateUpdateAllowed) {
        await InAppUpdate.performImmediateUpdate();
      } else if (updateInfo.flexibleUpdateAllowed) {
        await InAppUpdate.startFlexibleUpdate().then((result) {
          if (result == AppUpdateResult.success) {
            InAppUpdate.completeFlexibleUpdate();
          }
        });
      }
    }
  }

  Future<void> _fetchUserMenus() async {
    try {
      var res =
          await Api().getData("/menu-management/user-menus?platform=mobile");
      var body = json.decode(res.body);
      if (res.statusCode == 200) {
        if (mounted) {
          List<dynamic> rawMenus = body['data'] ?? [];
          setState(() {
            _userMenus = _flattenMenus(rawMenus);
            _isMenuLoading = false;
          });
        }
      } else {
        if (mounted) {
          setState(() {
            _isMenuLoading = false;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isMenuLoading = false;
        });
      }
    }
  }

  List<dynamic> _flattenMenus(List<dynamic> menus) {
    List<dynamic> flat = [];
    for (var menu in menus) {
      flat.add(menu);
      if (menu['children'] != null && (menu['children'] as List).isNotEmpty) {
        flat.addAll(_flattenMenus(menu['children']));
      }
    }
    return flat;
  }

  bool _hasAccess(String routeKey) {
    return _userMenus.any((menu) => menu['route'] == routeKey);
  }

  void _listenToFirebaseMessages() {
    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      print('Got a message whilst in the foreground!');
      print('Message data: ${message.data}');
      if (message.notification != null) {
        print('Message also contained a notification: ${message.notification}');
      }
    });
  }

  void _changeSelectedNavbar(int index) {
    setState(() {
      _selectedNavbar = index;
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      onPopInvoked: (didPop) {
        if (didPop && _selectedNavbar != 0) {
          setState(() {
            _selectedNavbar = 0;
          });
        }
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarDividerColor: Colors.transparent,
          systemNavigationBarIconBrightness: Brightness.dark,
          systemNavigationBarContrastEnforced: false,
        ),
        child: Scaffold(
          extendBody: true,
          body: Stack(
            children: [
              PageTransitionSwitcher(
                duration: const Duration(milliseconds: 500),
                transitionBuilder:
                    (child, primaryAnimation, secondaryAnimation) {
                  return FadeThroughTransition(
                    animation: primaryAnimation,
                    secondaryAnimation: secondaryAnimation,
                    fillColor: Colors.transparent,
                    child: child,
                  );
                },
                child: KeyedSubtree(
                  key: ValueKey<int>(_selectedNavbar),
                  child: navigationItems[_selectedNavbar]['widget'] as Widget,
                ),
              ),

              // Subtle bottom blur & fade behind the floating navigation pill
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: MediaQuery.of(context).padding.bottom + 88,
                child: IgnorePointer(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ShaderMask(
                        shaderCallback: (rect) => const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Colors.black],
                          stops: [0.0, 0.55],
                        ).createShader(rect),
                        blendMode: BlendMode.dstIn,
                        child: ClipRect(
                          child: BackdropFilter(
                            filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                            child: Container(color: Colors.transparent),
                          ),
                        ),
                      ),
                      Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.white.withOpacity(0.0),
                              Colors.white.withOpacity(0.42),
                              Colors.white.withOpacity(0.72),
                            ],
                            stops: const [0.0, 0.55, 1.0],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Dimmed Overlay
              if (_isMenuOpen)
                GestureDetector(
                  onTap: _toggleMenu,
                  child: Container(
                    color: Colors.black.withOpacity(0.4),
                  ),
                ),

              // Sub Menu Items (Radial Layout around FAB)
              if (_isMenuOpen || _animationController.isAnimating)
                Positioned.fill(
                  child: Builder(
                    builder: (context) {
                      // Collect visible menu items based on access
                      final List<Map<String, dynamic>> visibleItems = [];

                      bool accPresensi = _hasAccess('menu_presensi_online') || _hasAccess('e_presensi') || _hasAccess('presensi_online');
                      visibleItems.add({
                        'icon': Icons.location_on,
                        'label': 'Presensi',
                        'color': accPresensi ? const Color(0xFFFBC02D) : Colors.grey[400]!,
                        'disabled': !accPresensi,
                        'onTap': () {
                          _toggleMenu();
                          Navigator.push(context, MaterialPageRoute(builder: (context) => const EPresensiScreen(title: "Presensi Online")));
                        },
                      });

                      bool accDpjp = _hasAccess('presensi_dokter_dpjp') ||
                          _hasAccess('menu_presensi_dpjp') ||
                          _hasAccess('menu_presensi_dokter_dpjp');
                      bool accDokter = accDpjp || _hasAccess('menu_presensi_dokter') || accPresensi;
                      visibleItems.add({
                        'icon': Icons.medical_services_rounded,
                        'label': accDpjp ? 'Presensi DPJP' : 'Presensi Dokter',
                        'color': accDokter ? Colors.redAccent : Colors.grey[400]!,
                        'disabled': !accDokter,
                        'onTap': () {
                          _toggleMenu();
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) => accDpjp
                                  ? const PresensiDokterDpjpScreen()
                                  : const PresensiDokter(),
                            ),
                          );
                        },
                      });

                      bool accLembur = _hasAccess('menu_lembur');
                      visibleItems.add({
                        'icon': Icons.more_time_rounded,
                        'label': 'Lembur',
                        'color': accLembur ? Colors.cyan : Colors.grey[400]!,
                        'disabled': !accLembur,
                        'onTap': () {
                          _toggleMenu();
                          Navigator.push(context, MaterialPageRoute(builder: (context) => const LemburScreen(title: "Lembur")));
                        },
                      });

                      bool accCuti = _hasAccess('menu_cuti') || _hasAccess('cuti');
                      visibleItems.add({
                        'icon': Icons.calendar_month,
                        'label': 'Cuti',
                        'color': accCuti ? Colors.blue : Colors.grey[400]!,
                        'disabled': !accCuti,
                        'onTap': () {
                          _toggleMenu();
                          Navigator.push(context, MaterialPageRoute(builder: (context) => const Cuti(showForm: true)));
                        },
                      });

                      bool accJadwal = _hasAccess('menu_pengajuan_jadwal');
                      visibleItems.add({
                        'icon': Icons.event_note_rounded,
                        'label': 'Jadwal',
                        'color': accJadwal ? Colors.orange : Colors.grey[400]!,
                        'disabled': !accJadwal,
                        'onTap': () {
                          _toggleMenu();
                          Navigator.push(context, MaterialPageRoute(builder: (context) => const PengajuanJadwal()));
                        },
                      });

                      bool accSuratInternal = _hasAccess('menu_surat_internal');
                      visibleItems.add({
                        'icon': Icons.domain_rounded,
                        'label': 'S. Internal',
                        'color': accSuratInternal ? Colors.teal : Colors.grey[400]!,
                        'disabled': !accSuratInternal,
                        'onTap': () {
                          _toggleMenu();
                          Navigator.push(context, MaterialPageRoute(builder: (context) => const SuratInternalAddScreen()));
                        },
                      });

                      bool accSuratEksternal = _hasAccess('menu_surat_eksternal');
                      visibleItems.add({
                        'icon': Icons.public_rounded,
                        'label': 'S. Eksternal',
                        'color': accSuratEksternal ? Colors.indigo : Colors.grey[400]!,
                        'disabled': !accSuratEksternal,
                        'onTap': () {
                          _toggleMenu();
                          Navigator.push(context, MaterialPageRoute(builder: (context) => const SuratEksternalAddScreen()));
                        },
                      });

                      bool accHelpdesk = _hasAccess('menu_helpdesk');
                      visibleItems.add({
                        'icon': Icons.support_agent,
                        'label': 'Helpdesk',
                        'color': accHelpdesk ? Colors.redAccent : Colors.grey[400]!,
                        'disabled': !accHelpdesk,
                        'onTap': () {
                          _toggleMenu();
                          Navigator.push(context, MaterialPageRoute(builder: (context) => const HelpdeskFormScreen()));
                        },
                      });

                      bool accIkp = _hasAccess('lapor-ikp') || _hasAccess('menu_lapor_ikp') || _hasAccess('lapor_ikp');
                      visibleItems.add({
                        'icon': Icons.warning_amber_rounded,
                        'label': 'Lapor IKP',
                        'color': accIkp ? Colors.orange[800]! : Colors.grey[400]!,
                        'disabled': !accIkp,
                        'onTap': () {
                          _toggleMenu();
                          Navigator.push(context, MaterialPageRoute(builder: (context) => const LaporIkpFormScreen()));
                        },
                      });

                      // Calculate dynamic angles based on item count
                      final int count = visibleItems.length;
                      if (count == 0) return const SizedBox.shrink();

                      // For 1 item: center at 90°
                      // For 2+ items: evenly spread from 170° to 10°
                      final double startAngle = count == 1 ? 90.0 : 170.0;
                      final double endAngle = count == 1 ? 90.0 : 10.0;
                      final double step = count <= 1
                          ? 0.0
                          : (startAngle - endAngle) / (count - 1);

                      return Stack(
                        children: List.generate(count, (i) {
                          final item = visibleItems[i];
                          final double angle = startAngle - (step * i);
                          final isSelected = _selectedSubMenu != null && _selectedSubMenu!['label'] == item['label'];
                          return _buildRadialMenuItem(
                            icon: item['icon'] as IconData,
                            label: item['label'] as String,
                            color: item['color'] as Color,
                            angle: angle,
                            isSelected: isSelected,
                            onTap: () {
                              if (item['disabled'] == true) {
                                Msg.warning(context, featureNotAvailableMsg);
                              } else {
                                setState(() {
                                  _selectedSubMenu = item;
                                });
                              }
                            },
                            index: i,
                            totalCount: count,
                          );
                        }),
                      );
                    },
                  ),
                ),

              // Floating Selected Menu Action Button
              if (_isMenuOpen)
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: EdgeInsets.only(
                      bottom: MediaQuery.of(context).padding.bottom + 98.0,
                    ),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 280),
                      transitionBuilder: (child, animation) => ScaleTransition(
                        scale: CurvedAnimation(
                          parent: animation,
                          curve: Curves.easeOutBack,
                        ),
                        child: FadeTransition(
                          opacity: animation,
                          child: child,
                        ),
                      ),
                      child: _selectedSubMenu != null
                          ? GestureDetector(
                              key: ValueKey(_selectedSubMenu!['label']),
                              onTap: _selectedSubMenu!['onTap'] as VoidCallback,
                              child: Container(
                                constraints: const BoxConstraints(
                                  maxWidth: 185,
                                ),
                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(25),
                                  boxShadow: [
                                    BoxShadow(
                                      color: (_selectedSubMenu!['color'] as Color).withOpacity(0.3),
                                      blurRadius: 10,
                                      spreadRadius: 1,
                                      offset: const Offset(0, 4),
                                    ),
                                  ],
                                  border: Border.all(
                                    color: (_selectedSubMenu!['color'] as Color).withOpacity(0.7),
                                    width: 2.0,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _selectedSubMenu!['icon'] as IconData,
                                      color: _selectedSubMenu!['color'] as Color,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        _selectedSubMenu!['label'] as String,
                                        style: TextStyle(
                                          color: _selectedSubMenu!['color'] as Color,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Icon(
                                      Icons.arrow_forward_ios_rounded,
                                      color: (_selectedSubMenu!['color'] as Color).withOpacity(0.6),
                                      size: 12,
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : const SizedBox.shrink(key: ValueKey('empty')),
                    ),
                  ),
                ),
            ],
          ),
          bottomNavigationBar: _buildBottomNavigationBar(),
        ),
      ),
    );
  }

  Widget _buildRadialMenuItem({
    required IconData icon,
    required String label,
    required Color color,
    required double angle, // in degrees
    required VoidCallback onTap,
    required int index,
    required int totalCount,
    required bool isSelected,
  }) {
    const double radius = 136.0; // Balanced spacing without touching center pill
    final double radians = angle * math.pi / 180.0;
    final double centerY = MediaQuery.of(context).padding.bottom + 52.0;
    final double targetX = radius * math.cos(radians);
    final double targetY = radius * math.sin(radians);

    // Center-out staggered interval: middle items bloom first, side items fan out symmetrically
    final double mid = (totalCount - 1) / 2.0;
    final double maxDist = mid > 0 ? mid : 1.0;
    final double normDist = (index - mid).abs() / maxDist; // 0 (center) -> 1 (edges)
    final double start = normDist * 0.42;
    final double end = math.min(1.0, start + 0.58);

    final Animation<double> itemAnim = CurvedAnimation(
      parent: _animationController,
      curve: Interval(start, end, curve: Curves.easeOutBack),
    );
    final Animation<double> opacityAnim = CurvedAnimation(
      parent: _animationController,
      curve: Interval(start, math.min(1.0, start + 0.25), curve: Curves.easeOut),
    );

    return Align(
      alignment: Alignment.bottomCenter,
      child: AnimatedBuilder(
        animation: _animationController,
        builder: (context, child) {
          final double t = itemAnim.value.clamp(0.0, 1.15);
          return Transform.translate(
            offset: Offset(targetX * t, -(centerY + targetY * t)),
            child: Transform.scale(
              scale: itemAnim.value.clamp(0.0, 1.2),
              child: Opacity(
                opacity: opacityAnim.value.clamp(0.0, 1.0),
                child: child,
              ),
            ),
          );
        },
        child: AnimatedScale(
          scale: isSelected ? 1.22 : 1.0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutBack,
          child: FloatingActionButton.small(
            heroTag: 'sub-fab-$index',
            onPressed: onTap,
            backgroundColor: isSelected ? color : Colors.white,
            foregroundColor: isSelected ? Colors.white : color,
            elevation: isSelected ? 8 : 4,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(100),
              side: BorderSide(
                color: isSelected ? Colors.white : color.withOpacity(0.55),
                width: isSelected ? 2.0 : 2.5,
              ),
            ),
            child: Icon(icon, size: 20),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomNavigationBar() {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              height: 62,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(36),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF0F172A).withOpacity(0.10),
                    blurRadius: 24,
                    spreadRadius: 0,
                    offset: const Offset(0, 8),
                  ),
                  BoxShadow(
                    color: primaryColor.withOpacity(0.10),
                    blurRadius: 12,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(36),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.95),
                      borderRadius: BorderRadius.circular(36),
                      border: Border.all(
                        color: const Color(0xFFE2E8F0),
                        width: 1.2,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        _buildNavItem(
                          activeIcon: Icons.home_rounded,
                          inactiveIcon: Icons.home_outlined,
                          label: 'Home',
                          index: 0,
                        ),
                        const SizedBox(width: 8),
                        _buildCenterMenuButton(),
                        const SizedBox(width: 8),
                        _buildProfileNavItem(1),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCenterMenuButton() {
    return GestureDetector(
      onTap: _toggleMenu,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: _isMenuOpen
                ? [const Color(0xFFEF4444), const Color(0xFFDC2626)]
                : [primaryColor, const Color(0xFF0284C7)],
          ),
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: (_isMenuOpen ? const Color(0xFFEF4444) : primaryColor)
                  .withOpacity(0.12),
              blurRadius: 3,
              spreadRadius: 0,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Center(
          child: RotationTransition(
            turns: Tween(begin: 0.0, end: 0.125).animate(_expandAnimation),
            child: const Icon(
              Icons.add_rounded,
              size: 28,
              color: Colors.white,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNavItem({
    required IconData activeIcon,
    required IconData inactiveIcon,
    required String label,
    required int index,
  }) {
    final bool isSelected = _selectedNavbar == index && !_isMenuOpen;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (_isMenuOpen) _toggleMenu();
        _changeSelectedNavbar(index);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        height: 46,
        padding: EdgeInsets.symmetric(horizontal: isSelected ? 18 : 16),
        decoration: BoxDecoration(
          color: isSelected ? primaryColor.withOpacity(0.11) : Colors.transparent,
          borderRadius: BorderRadius.circular(26),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isSelected ? activeIcon : inactiveIcon,
              color: isSelected ? primaryColor : const Color(0xFF64748B),
              size: 24,
            ),
            if (isSelected) ...[
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  color: primaryColor,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildProfileNavItem(int index) {
    final bool isSelected = _selectedNavbar == index && !_isMenuOpen;
    final bool hasPhoto = _userPhoto != null && _userPhoto!.isNotEmpty;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (_isMenuOpen) _toggleMenu();
        _changeSelectedNavbar(index);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        height: 46,
        padding: EdgeInsets.symmetric(horizontal: isSelected ? 16 : 14),
        decoration: BoxDecoration(
          color: isSelected ? primaryColor.withOpacity(0.11) : Colors.transparent,
          borderRadius: BorderRadius.circular(26),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 28,
              height: 28,
              padding: const EdgeInsets.all(1.5),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: isSelected ? primaryColor : const Color(0xFFCBD5E1),
                  width: isSelected ? 2.0 : 1.3,
                ),
              ),
              child: ClipOval(
                child: hasPhoto
                    ? Image.network(
                        photoUrl + _userPhoto!,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Container(
                          color: const Color(0xFFF1F5F9),
                          child: Icon(
                            Icons.person_rounded,
                            size: 16,
                            color: isSelected ? primaryColor : const Color(0xFF64748B),
                          ),
                        ),
                      )
                    : Container(
                        color: const Color(0xFFF1F5F9),
                        child: Icon(
                          Icons.person_rounded,
                          size: 16,
                          color: isSelected ? primaryColor : const Color(0xFF64748B),
                        ),
                      ),
              ),
            ),
            if (isSelected) ...[
              const SizedBox(width: 7),
              Text(
                'Profil',
                style: TextStyle(
                  color: primaryColor,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
