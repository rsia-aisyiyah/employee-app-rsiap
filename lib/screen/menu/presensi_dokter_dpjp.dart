import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:get_storage/get_storage.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:rsia_employee_app/api/request.dart';
import 'package:rsia_employee_app/config/colors.dart';
import 'package:rsia_employee_app/services/face_detection_service.dart';
import 'package:rsia_employee_app/services/location_service.dart';
import 'package:rsia_employee_app/utils/msg.dart';

class PresensiDokterDpjpScreen extends StatefulWidget {
  const PresensiDokterDpjpScreen({super.key});

  @override
  State<PresensiDokterDpjpScreen> createState() =>
      _PresensiDokterDpjpScreenState();
}

class _PresensiDokterDpjpScreenState extends State<PresensiDokterDpjpScreen>
    with SingleTickerProviderStateMixin {
  final FaceDetectionService _faceDetectionService = FaceDetectionService();
  final LocationService _locationService = LocationService();
  final TextEditingController _catatanController = TextEditingController();
  final GetStorage _box = GetStorage();

  // Camera & Liveness
  CameraController? _cameraController;
  List<CameraDescription> _cameras = [];
  bool _isCameraMode = false;
  bool _isCameraInitialized = false;
  bool _isProcessingFrame = false;
  bool _isFaceDetected = false;
  bool _isFaceInPosition = false;
  bool _livenessPassed = false;
  String? _livenessChallenge;
  String _livenessInstruction = "Posisikan wajah Anda di dalam bingkai";
  final Rect _targetRect = const Rect.fromLTWH(0.15, 0.22, 0.7, 0.52);

  late AnimationController _scanController;
  late Animation<double> _scanAnimation;

  // Loading & Error
  bool _isLoading = true;
  bool _isSubmitting = false;
  String _loadingMessage = "Memuat status presensi...";
  String? _errorMessage;

  // Status Data from /presensi-dokter-dpjp/status
  String _nextAction = 'check_in'; // 'check_in' | 'check_out'
  String _suggestedShift = 'Pagi';
  int _nextSessionNum = 1;
  bool _faceRegistered = true;
  bool _isStaleSession = false;
  Map<String, dynamic>? _activeSession;
  List<dynamic> _todaySessions = [];
  List<dynamic> _todaySchedules = [];
  String _hariKerja = '';

  // Active session live timer
  Timer? _elapsedTimer;
  int _elapsedSeconds = 0;

  // Check-In / Check-Out options
  bool _forceCloseStale = false;
  String _selectedAktivitas = 'Poliklinik';
  final List<Map<String, dynamic>> _aktivitasOptions = [
    {'label': 'Poliklinik', 'icon': Icons.local_hospital_rounded},
    {'label': 'Visite Ranap', 'icon': Icons.bed_rounded},
    {'label': 'Tindakan / OK', 'icon': Icons.medical_services_rounded},
    {'label': 'IGD / Konsul', 'icon': Icons.emergency_rounded},
    {'label': 'Lainnya', 'icon': Icons.more_horiz_rounded},
  ];

  // Location
  double _centerLat = -6.941626450136709;
  double _centerLng = 109.65246501663937;
  double _maxRadius = 50;
  Position? _currentPosition;
  double? _distanceMeters;
  bool _isWithinLocation = false;
  bool _isCheckingLocation = false;
  String? _locationError;

  @override
  void initState() {
    super.initState();
    _scanController = AnimationController(
      duration: const Duration(seconds: 2),
      vsync: this,
    )..repeat(reverse: true);
    _scanAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(_scanController);
    _loadInitialData();
  }

  @override
  void dispose() {
    _elapsedTimer?.cancel();
    _disposeCamera();
    _scanController.dispose();
    _faceDetectionService.dispose();
    _catatanController.dispose();
    super.dispose();
  }

  Future<void> _disposeCamera() async {
    try {
      if (_cameraController != null) {
        if (_cameraController!.value.isStreamingImages) {
          await _cameraController!.stopImageStream();
        }
        await _cameraController!.dispose();
        _cameraController = null;
      }
    } catch (_) {}
  }

  Future<void> _loadInitialData() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _loadingMessage = "Memuat status presensi...";
    });

    await Future.wait([
      _fetchStatus(),
      _refreshLocation(),
    ]);

    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _fetchStatus() async {
    final nik = _box.read('sub')?.toString() ?? '';
    if (nik.isEmpty) {
      _errorMessage = "NIK pegawai tidak ditemukan. Silakan login ulang.";
      return;
    }

    try {
      final res = await Api().getData('/presensi-dokter-dpjp/status?nik=$nik');
      final body = json.decode(res.body);

      if (res.statusCode == 200 && body['success'] == true) {
        final data = body['data'] as Map<String, dynamic>;
        final config = (data['config'] as Map<String, dynamic>?) ?? {};

        if (mounted) {
          setState(() {
            _nextAction = data['next_action']?.toString() ?? 'check_in';
            _suggestedShift = data['suggested_shift']?.toString() ?? 'Pagi';
            _nextSessionNum = (data['next_session_num'] as num?)?.toInt() ?? 1;
            _faceRegistered = data['face_registered'] == true;
            _isStaleSession = data['is_stale_session'] == true;
            _activeSession = data['active_session'] as Map<String, dynamic>?;
            _todaySessions = (data['today_sessions'] as List?) ?? [];
            _todaySchedules = (data['today_schedules'] as List?) ?? [];
            _hariKerja = data['hari_kerja']?.toString() ?? '';

            _centerLat =
                (config['center_lat'] as num?)?.toDouble() ?? _centerLat;
            _centerLng =
                (config['center_lng'] as num?)?.toDouble() ?? _centerLng;
            _maxRadius = (config['radius'] as num?)?.toDouble() ?? _maxRadius;

            _forceCloseStale = false;
            _startElapsedTimer();
          });
        }
      } else {
        final rawMsg = (body is Map ? body['message']?.toString() : null) ?? '';
        _errorMessage = rawMsg.trim().isNotEmpty
            ? rawMsg
            : (res.statusCode == 404
                ? "Layanan presensi dokter belum tersedia di server (404). Pastikan backend API terbaru sudah ter-deploy."
                : "Gagal memuat status presensi (HTTP ${res.statusCode})");
      }
    } catch (e) {
      _errorMessage = "Terjadi kesalahan koneksi: $e";
    }
  }

  void _startElapsedTimer() {
    _elapsedTimer?.cancel();
    if (_activeSession == null) {
      _elapsedSeconds = 0;
      return;
    }

    final jamDatangStr = _activeSession!['jam_datang']?.toString();
    if (jamDatangStr != null) {
      final parsed = DateTime.tryParse(jamDatangStr.replaceFirst(' ', 'T'));
      if (parsed != null) {
        _elapsedSeconds = max(0, DateTime.now().difference(parsed).inSeconds);
      } else {
        _elapsedSeconds =
            ((_activeSession!['elapsed_minutes'] as num?)?.toInt() ?? 0) * 60;
      }
    }

    _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _elapsedSeconds++);
      }
    });
  }

  Future<void> _refreshLocation() async {
    if (mounted) {
      setState(() {
        _isCheckingLocation = true;
        _locationError = null;
      });
    }

    try {
      final statuses = await [Permission.location].request();
      if (statuses[Permission.location] != PermissionStatus.granted) {
        throw "Izin lokasi diperlukan untuk presensi.";
      }

      final pos = await _locationService.getCurrentPosition();
      final distance = Geolocator.distanceBetween(
        pos.latitude,
        pos.longitude,
        _centerLat,
        _centerLng,
      );

      if (mounted) {
        setState(() {
          _currentPosition = pos;
          _distanceMeters = distance;
          _isWithinLocation = distance <= _maxRadius;
          _isCheckingLocation = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isWithinLocation = false;
          _locationError = e.toString();
          _isCheckingLocation = false;
        });
      }
    }
  }

  // --- Camera & Liveness Flow ---

  Future<void> _openFaceVerification({bool forceCloseStale = false}) async {
    if (!_faceRegistered) {
      Msg.error(
        context,
        "Wajah Anda belum terdaftar. Silakan daftarkan wajah terlebih dahulu di menu E-Presensi.",
      );
      return;
    }

    await _refreshLocation();
    if (!mounted) return;

    if (!_isWithinLocation) {
      Msg.error(
        context,
        _locationError ??
            "Anda berada di luar area RS (${_distanceMeters?.toInt() ?? '-'}m / maks ${_maxRadius.toInt()}m).",
      );
      return;
    }

    final camStatus = await Permission.camera.request();
    if (camStatus != PermissionStatus.granted) {
      if (mounted) {
        Msg.error(context, "Izin kamera diperlukan untuk verifikasi wajah.");
      }
      return;
    }

    setState(() {
      _forceCloseStale = forceCloseStale;
      _isCameraMode = true;
      _isCameraInitialized = false;
      _isFaceDetected = false;
      _isFaceInPosition = false;
      _livenessPassed = false;
      _generateLivenessChallenge();
    });

    await _initializeCamera();
  }

  Future<void> _closeFaceVerification() async {
    await _disposeCamera();
    if (mounted) {
      setState(() {
        _isCameraMode = false;
        _isCameraInitialized = false;
        _isSubmitting = false;
      });
    }
  }

  Future<void> _initializeCamera() async {
    try {
      _cameras = await availableCameras();
      final frontCamera = _cameras.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.front,
        orElse: () => _cameras.first,
      );

      _cameraController = CameraController(
        frontCamera,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: Platform.isAndroid
            ? ImageFormatGroup.nv21
            : ImageFormatGroup.bgra8888,
      );

      await _cameraController!.initialize();
      if (mounted && _isCameraMode) {
        setState(() => _isCameraInitialized = true);
        _startImageStream();
      }
    } catch (e) {
      if (mounted) {
        Msg.error(context, "Gagal membuka kamera: $e");
        _closeFaceVerification();
      }
    }
  }

  void _generateLivenessChallenge() {
    final challenges = ['blink', 'smile'];
    _livenessChallenge = challenges[Random().nextInt(challenges.length)];
    _livenessInstruction = _livenessChallenge == 'blink'
        ? "Kedipkan mata Anda"
        : "Senyum ke arah kamera";
  }

  void _startImageStream() {
    int frameCount = 0;
    _cameraController?.startImageStream((CameraImage image) async {
      frameCount++;
      if (frameCount % 3 != 0) return;
      if (_isProcessingFrame || _livenessPassed || !_isCameraMode) return;

      _isProcessingFrame = true;
      try {
        final inputImage = _inputImageFromCameraImage(image);
        if (inputImage == null || inputImage.metadata == null) return;
        final faces = await _faceDetectionService.processImage(inputImage);
        if (mounted && _isCameraMode) {
          final rotation = inputImage.metadata!.rotation;
          final bool isRotated = rotation == InputImageRotation.rotation90deg ||
              rotation == InputImageRotation.rotation270deg;
          final double effectiveW =
              isRotated ? image.height.toDouble() : image.width.toDouble();
          final double effectiveH =
              isRotated ? image.width.toDouble() : image.height.toDouble();
          await _processFaces(faces, Size(effectiveW, effectiveH));
        }
      } catch (_) {
        // Ignore transient frame errors
      } finally {
        _isProcessingFrame = false;
      }
    });
  }

  Future<void> _processFaces(List<Face> faces, Size imageSize) async {
    if (_livenessPassed || !_isCameraMode) return;

    if (faces.isEmpty) {
      setState(() {
        _isFaceDetected = false;
        _isFaceInPosition = false;
        _livenessInstruction = "Posisikan wajah Anda di dalam bingkai";
      });
      return;
    }

    if (faces.length > 1) {
      setState(() {
        _isFaceDetected = false;
        _isFaceInPosition = false;
        _livenessInstruction = "Hanya satu wajah diperbolehkan";
      });
      return;
    }

    final face = faces.first;
    setState(() => _isFaceDetected = true);

    final validation = _faceDetectionService.validateFacePosition(
      face: face,
      imageSize: imageSize,
      targetRect: _targetRect,
      livenessChallenge: _livenessChallenge,
    );

    if (validation.isValid != _isFaceInPosition ||
        (!validation.isValid &&
            _livenessInstruction != validation.instruction)) {
      setState(() {
        _isFaceInPosition = validation.isValid;
        _livenessInstruction = validation.instruction;
      });
    }

    if (!_isFaceInPosition) return;

    bool challengePassed = false;
    switch (_livenessChallenge) {
      case 'blink':
        challengePassed = _faceDetectionService.detectBlink(face);
        break;
      case 'smile':
        challengePassed = _faceDetectionService.detectSmile(face);
        break;
    }

    if (challengePassed) {
      setState(() {
        _livenessPassed = true;
        _livenessInstruction = "Verifikasi Berhasil! Memproses...";
      });

      try {
        if (_cameraController != null &&
            _cameraController!.value.isStreamingImages) {
          await _cameraController!.stopImageStream();
        }
        await Future.delayed(const Duration(milliseconds: 250));
        if (mounted) await _takePictureAndSubmit();
      } catch (_) {
        if (mounted) await _takePictureAndSubmit();
      }
    }
  }

  Future<void> _takePictureAndSubmit() async {
    if (_isSubmitting) return;
    setState(() {
      _isSubmitting = true;
      _loadingMessage = "Mengompres & memverifikasi wajah...";
    });

    try {
      final XFile image = await _cameraController!.takePicture();
      final File compressedFile =
          await FaceDetectionService.compressImage(File(image.path));

      final bool isCheckIn = _nextAction == 'check_in' || _forceCloseStale;
      final String endpoint = isCheckIn
          ? '/presensi-dokter-dpjp/check-in'
          : '/presensi-dokter-dpjp/check-out';

      final Map<String, String> body = {
        'nik': _box.read('sub')?.toString() ?? '',
        'latitude':
            _currentPosition?.latitude.toString() ?? _centerLat.toString(),
        'longitude':
            _currentPosition?.longitude.toString() ?? _centerLng.toString(),
      };

      if (isCheckIn && _forceCloseStale) {
        body['force_close_stale'] = '1';
      } else if (!isCheckIn) {
        body['aktivitas'] = _selectedAktivitas;
        final note = _catatanController.text.trim();
        if (note.isNotEmpty) {
          body['catatan'] = note;
        }
      }

      final response = await Api().postMultipart(
        body,
        compressedFile,
        endpoint,
        fieldName: 'photo',
      );
      if (await compressedFile.exists()) await compressedFile.delete();

      final jsonData = jsonDecode(response.body);
      if (response.statusCode == 200 || response.statusCode == 201) {
        await _disposeCamera();
        if (mounted) {
          setState(() {
            _isCameraMode = false;
            _isSubmitting = false;
            _catatanController.clear();
          });
          Msg.success(
            context,
            jsonData['message']?.toString() ?? "Presensi DPJP berhasil!",
          );
          await _loadInitialData();
        }
      } else {
        throw jsonData['message']?.toString() ??
            "Gagal (${response.statusCode})";
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _livenessPassed = false;
          _generateLivenessChallenge();
        });
        Msg.error(context, "Gagal memproses: $e");
        _startImageStream();
      }
    }
  }

  final _orientations = {
    DeviceOrientation.portraitUp: 0,
    DeviceOrientation.landscapeLeft: 90,
    DeviceOrientation.portraitDown: 180,
    DeviceOrientation.landscapeRight: 270,
  };

  InputImage? _inputImageFromCameraImage(CameraImage image) {
    if (_cameraController == null || _cameras.isEmpty) return null;
    final camera = _cameras.firstWhere(
      (c) => c.lensDirection == CameraLensDirection.front,
      orElse: () => _cameras.first,
    );
    final sensorOrientation = camera.sensorOrientation;
    InputImageRotation? rotation;
    if (Platform.isIOS) {
      rotation = InputImageRotationValue.fromRawValue(sensorOrientation);
    } else if (Platform.isAndroid) {
      var rotationCompensation =
          _orientations[_cameraController!.value.deviceOrientation];
      if (rotationCompensation == null) return null;
      if (camera.lensDirection == CameraLensDirection.front) {
        rotationCompensation = (sensorOrientation + rotationCompensation) % 360;
      } else {
        rotationCompensation =
            (sensorOrientation - rotationCompensation + 360) % 360;
      }
      rotation = InputImageRotationValue.fromRawValue(rotationCompensation);
    }
    if (rotation == null) return null;
    final format = InputImageFormatValue.fromRawValue(image.format.raw);
    if (format == null || image.planes.isEmpty) return null;

    return InputImage.fromBytes(
      bytes: _concatenatePlanes(image.planes),
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: image.planes[0].bytesPerRow,
      ),
    );
  }

  Uint8List _concatenatePlanes(List<Plane> planes) {
    final WriteBuffer allBytes = WriteBuffer();
    for (final Plane plane in planes) {
      allBytes.putUint8List(plane.bytes);
    }
    return allBytes.done().buffer.asUint8List();
  }

  // --- Helpers ---

  String _formatDuration(int totalSeconds) {
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    return '${hours.toString().padLeft(2, '0')}:'
        '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}';
  }

  // --- UI ---

  @override
  Widget build(BuildContext context) {
    if (_isCameraMode) {
      return _buildFaceScanScreen();
    }

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: primaryColor,
        foregroundColor: Colors.white,
        elevation: 0,
        centerTitle: true,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              "Presensi Dokter",
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            Text(
              "Otomatis Check-In/Out · Multi-Sesi",
              style: TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          IconButton(
            onPressed: _isLoading ? null : _loadInitialData,
            icon: const Icon(Icons.refresh_rounded),
            tooltip: "Perbarui Status",
          ),
        ],
      ),
      body: _isLoading
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: primaryColor),
                  const SizedBox(height: 16),
                  Text(
                    _loadingMessage,
                    style: TextStyle(
                      color: Colors.grey.shade700,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            )
          : _errorMessage != null
              ? _buildErrorView()
              : RefreshIndicator(
                  onRefresh: _loadInitialData,
                  color: primaryColor,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!_faceRegistered) _buildFaceNotRegisteredBanner(),
                        if (_isStaleSession) _buildStaleSessionBanner(),
                        _buildMainActionCard(),
                        const SizedBox(height: 16),
                        _buildSchedulesCard(),
                        const SizedBox(height: 16),
                        _buildTodayTimelineCard(),
                      ],
                    ),
                  ),
                ),
    );
  }

  Widget _buildErrorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded,
                size: 56, color: Colors.red.shade400),
            const SizedBox(height: 12),
            Text(
              (_errorMessage ?? '').trim().isNotEmpty
                  ? _errorMessage!
                  : "Terjadi kesalahan saat memuat data",
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: Colors.black87,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: _loadInitialData,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text("Coba Lagi"),
              style: ElevatedButton.styleFrom(
                backgroundColor: primaryColor,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFaceNotRegisteredBanner() {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.red.shade50,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.red.shade200),
      ),
      child: Row(
        children: [
          Icon(Icons.face_retouching_off_rounded, color: Colors.red.shade700),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              "Data wajah belum terdaftar. Daftarkan wajah terlebih dahulu melalui menu E-Presensi.",
              style: TextStyle(
                fontSize: 12.5,
                color: Colors.red.shade900,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStaleSessionBanner() {
    final jamMasuk = _activeSession?['jam_datang']?.toString() ?? '-';
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.amber.shade50,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.amber.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.amber.shade800),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  "Sesi Sebelumnya Belum Check-Out",
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Colors.amber.shade900,
                    fontSize: 13.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            "Anda memiliki sesi aktif sejak $jamMasuk yang belum ditutup. Anda dapat Check-Out sesi tersebut di bawah, atau tutup otomatis dan mulai Check-In baru.",
            style: TextStyle(fontSize: 12, color: Colors.amber.shade900),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _openFaceVerification(forceCloseStale: true),
              icon: const Icon(Icons.restart_alt_rounded, size: 18),
              label: const Text("Tutup Sesi Lama & Check-In Baru"),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.amber.shade900,
                side: BorderSide(color: Colors.amber.shade700),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMainActionCard() {
    final bool isCheckIn = _nextAction == 'check_in';
    final Color accentColor = isCheckIn ? primaryColor : Colors.teal.shade600;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top Status Badge
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: accentColor.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isCheckIn
                          ? Icons.login_rounded
                          : Icons.timelapse_rounded,
                      size: 15,
                      color: accentColor,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      isCheckIn
                          ? "SIAP CHECK-IN · SESI KE-$_nextSessionNum"
                          : "SESI AKTIF · SIAP CHECK-OUT",
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: accentColor,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  isCheckIn
                      ? "Shift $_suggestedShift"
                      : "Shift ${_activeSession?['shift'] ?? _suggestedShift}",
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.grey.shade800,
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 16),

          if (isCheckIn) ...[
            const Text(
              "Mulai Sesi Kehadiran",
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: Colors.black87,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              "Tidak perlu memilih jadwal terlebih dahulu. Shift terbaca otomatis sesuai waktu kedatangan Anda.",
              style: TextStyle(
                fontSize: 13,
                color: Colors.grey.shade600,
                height: 1.4,
              ),
            ),
          ] else ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Durasi Berjalan",
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey.shade600,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _formatDuration(_elapsedSeconds),
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w900,
                        color: accentColor,
                        fontFeatures: const [ui.FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      "Check-In Pukul",
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Colors.grey.shade600,
                      ),
                    ),
                    Text(
                      _activeSession?['jam_masuk']?.toString() ?? '-',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: Colors.black87,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Divider(height: 1),
            const SizedBox(height: 14),
            const Text(
              "Aktivitas Sesi Ini",
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: Colors.black87,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _aktivitasOptions.map((opt) {
                final label = opt['label'] as String;
                final icon = opt['icon'] as IconData;
                final selected = _selectedAktivitas == label;
                return ChoiceChip(
                  avatar: Icon(
                    icon,
                    size: 16,
                    color: selected ? Colors.white : Colors.grey.shade700,
                  ),
                  label: Text(label),
                  selected: selected,
                  selectedColor: accentColor,
                  backgroundColor: Colors.grey.shade100,
                  labelStyle: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: selected ? Colors.white : Colors.black87,
                  ),
                  onSelected: (_) {
                    setState(() => _selectedAktivitas = label);
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _catatanController,
              maxLength: 60,
              decoration: InputDecoration(
                hintText: "Catatan singkat (opsional, misal: Poli Anak)",
                hintStyle: TextStyle(fontSize: 12.5, color: Colors.grey.shade400),
                isDense: true,
                counterText: "",
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                filled: true,
                fillColor: Colors.grey.shade50,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: Colors.grey.shade300),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: Colors.grey.shade300),
                ),
              ),
            ),
          ],

          const SizedBox(height: 14),

          // Location Status Pill
          _buildLocationPill(),

          const SizedBox(height: 16),

          // Main CTA Button
          SizedBox(
            width: double.infinity,
            height: 50,
            child: ElevatedButton.icon(
              onPressed: () => _openFaceVerification(),
              icon: Icon(
                isCheckIn ? Icons.face_rounded : Icons.logout_rounded,
              ),
              label: Text(
                isCheckIn
                    ? "Check-In Sekarang (Scan Wajah)"
                    : "Check-Out Sesi Ini (Scan Wajah)",
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: accentColor,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocationPill() {
    Color pillColor;
    IconData pillIcon;
    String pillText;

    if (_isCheckingLocation) {
      pillColor = Colors.blueGrey;
      pillIcon = Icons.my_location_rounded;
      pillText = "Memeriksa lokasi GPS...";
    } else if (_locationError != null) {
      pillColor = Colors.red.shade700;
      pillIcon = Icons.location_off_rounded;
      pillText = _locationError!;
    } else if (_isWithinLocation) {
      pillColor = Colors.green.shade700;
      pillIcon = Icons.verified_rounded;
      pillText =
          "Dalam radius RS (${_distanceMeters?.toInt() ?? 0}m / maks ${_maxRadius.toInt()}m)";
    } else {
      pillColor = Colors.red.shade700;
      pillIcon = Icons.location_off_rounded;
      pillText =
          "Di luar radius RS (${_distanceMeters?.toInt() ?? '-'}m / maks ${_maxRadius.toInt()}m)";
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: pillColor.withOpacity(0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: pillColor.withOpacity(0.25)),
      ),
      child: Row(
        children: [
          Icon(pillIcon, size: 17, color: pillColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              pillText,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: pillColor,
              ),
            ),
          ),
          InkWell(
            onTap: _isCheckingLocation ? null : _refreshLocation,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(Icons.refresh_rounded, size: 17, color: pillColor),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSchedulesCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.calendar_today_rounded, size: 17, color: primaryColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  "Jadwal Poliklinik Hari Ini ($_hariKerja)",
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Colors.black87,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.blue.shade50,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  "Informatif",
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.blue.shade700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_todaySchedules.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.grey.shade50,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                "Tidak ada jadwal poliklinik terjadwal hari ini. Anda tetap dapat melakukan presensi untuk Visite Ranap, Tindakan/OK, atau Konsul.",
                style: TextStyle(
                  fontSize: 12.5,
                  color: Colors.grey.shade600,
                  height: 1.4,
                ),
              ),
            )
          else
            Column(
              children: _todaySchedules.map((sch) {
                final nmPoli = sch['nm_poli']?.toString() ?? '-';
                final mulai = (sch['jam_mulai']?.toString() ?? '').length >= 5
                    ? sch['jam_mulai'].toString().substring(0, 5)
                    : (sch['jam_mulai']?.toString() ?? '-');
                final selesai =
                    (sch['jam_selesai']?.toString() ?? '').length >= 5
                        ? sch['jam_selesai'].toString().substring(0, 5)
                        : (sch['jam_selesai']?.toString() ?? '-');
                final kuota = sch['kuota']?.toString() ?? '-';

                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade50,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.grey.shade200),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: primaryColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          nmPoli,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Colors.black87,
                          ),
                        ),
                      ),
                      Text(
                        "$mulai - $selesai",
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: primaryColor,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade200,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          "Kuota $kuota",
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.grey.shade700,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }

  Widget _buildTodayTimelineCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.history_rounded, size: 18, color: Colors.teal.shade600),
              const SizedBox(width: 8),
              const Text(
                "Riwayat Sesi Hari Ini",
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Colors.black87,
                ),
              ),
              const Spacer(),
              Text(
                "${_todaySessions.length} Sesi Selesai",
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey.shade600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_todaySessions.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.grey.shade50,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                "Belum ada sesi yang selesai hari ini.",
                style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
              ),
            )
          else
            Column(
              children: _todaySessions.map((ses) {
                final sesiKe = ses['sesi_ke']?.toString() ?? '-';
                final shift = ses['shift']?.toString() ?? '-';
                final masuk = ses['jam_masuk']?.toString() ?? '-';
                final pulang = ses['jam_pulang']?.toString() ?? '-';
                final durasi = ses['durasi']?.toString() ?? '-';
                final ket = ses['keterangan']?.toString() ?? '';

                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.teal.shade50.withOpacity(0.45),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.teal.shade100),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.teal.shade600,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              "Sesi #$sesiKe · $shift",
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const Spacer(),
                          Text(
                            "$masuk – $pulang",
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: Colors.black87,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Icon(Icons.schedule_rounded,
                              size: 14, color: Colors.grey.shade600),
                          const SizedBox(width: 4),
                          Text(
                            "Durasi: $durasi",
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey.shade700,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (ket.isNotEmpty) ...[
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                "• $ket",
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey.shade700,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }

  // --- Face Scan Screen ---

  Widget _buildFaceScanScreen() {
    return Scaffold(
      backgroundColor: Colors.white,
      body: Stack(
        children: [
          if (_isCameraInitialized && _cameraController != null)
            Positioned.fill(
              child: FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(
                  width: _cameraController!.value.previewSize?.height ?? 1,
                  height: _cameraController!.value.previewSize?.width ?? 1,
                  child: CameraPreview(_cameraController!),
                ),
              ),
            )
          else
            const Center(child: CircularProgressIndicator()),

          // Face Oval Overlay
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _scanAnimation,
              builder: (context, child) {
                return CustomPaint(
                  painter: _DpjpFaceOverlayPainter(
                    isFaceInPosition: _isFaceInPosition,
                    targetRect: _targetRect,
                    scanLineY: _scanAnimation.value,
                  ),
                );
              },
            ),
          ),

          // Top Bar
          Positioned(
            top: MediaQuery.of(context).padding.top + 12,
            left: 16,
            right: 16,
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: Colors.black.withOpacity(0.06),
                  child: IconButton(
                    icon: const Icon(Icons.arrow_back_rounded,
                        color: Colors.black87),
                    onPressed: _isSubmitting ? null : _closeFaceVerification,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        (_nextAction == 'check_in' || _forceCloseStale)
                            ? "Check-In Dokter DPJP"
                            : "Check-Out Dokter DPJP",
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: Colors.black87,
                        ),
                      ),
                      Text(
                        (_nextAction == 'check_in' || _forceCloseStale)
                            ? "Sesi ke-$_nextSessionNum · Shift $_suggestedShift"
                            : "Aktivitas: $_selectedAktivitas",
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade700,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Instruction Card at Bottom
          Positioned(
            bottom: MediaQuery.of(context).padding.bottom + 28,
            left: 0,
            right: 0,
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 28),
              padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 20),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.92),
                borderRadius: BorderRadius.circular(28),
                border: Border.all(
                  color:
                      _isFaceInPosition ? Colors.green.shade400 : Colors.black12,
                  width: 1.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.08),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                    decoration: BoxDecoration(
                      color: (_isFaceInPosition ? Colors.green : primaryColor)
                          .withOpacity(0.1),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      _isSubmitting
                          ? "MEMPROSES..."
                          : (_livenessPassed
                              ? "TERVERIFIKASI"
                              : "VERIFIKASI WAJAH"),
                      style: TextStyle(
                        color: _isFaceInPosition
                            ? Colors.green.shade700
                            : primaryColor,
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.8,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (_isSubmitting)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: primaryColor,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          _loadingMessage,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    )
                  else
                    Text(
                      !_isFaceDetected
                          ? "Posisikan wajah Anda di dalam bingkai"
                          : _livenessInstruction,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.black87,
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        height: 1.3,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DpjpFaceOverlayPainter extends CustomPainter {
  final bool isFaceInPosition;
  final Rect targetRect;
  final double scanLineY;

  _DpjpFaceOverlayPainter({
    required this.isFaceInPosition,
    required this.targetRect,
    this.scanLineY = 0,
  });

  Path _getFacePath(Rect rect) {
    final double w = rect.width;
    final double h = rect.height;
    final double x = rect.left;
    final double y = rect.top;

    final path = Path();
    path.moveTo(x + w * 0.5, y);
    path.cubicTo(
      x + w * 0.85,
      y,
      x + w * 0.98,
      y + h * 0.22,
      x + w * 0.95,
      y + h * 0.48,
    );
    path.cubicTo(
      x + w * 0.90,
      y + h * 0.72,
      x + w * 0.72,
      y + h * 1.0,
      x + w * 0.50,
      y + h * 1.0,
    );
    path.cubicTo(
      x + w * 0.28,
      y + h * 1.0,
      x + w * 0.10,
      y + h * 0.72,
      x + w * 0.05,
      y + h * 0.48,
    );
    path.cubicTo(
      x + w * 0.02,
      y + h * 0.22,
      x + w * 0.15,
      y,
      x + w * 0.50,
      y,
    );
    path.close();
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final frameWidth = size.width * targetRect.width;
    final center = Offset(
      size.width * targetRect.center.dx,
      size.height * targetRect.center.dy,
    );
    final frameHeight = frameWidth * 1.25;
    final frameRect = Rect.fromCenter(
      center: center,
      width: frameWidth,
      height: frameHeight,
    );

    final facePath = _getFacePath(frameRect);

    final bgPaint = Paint()..color = Colors.white;
    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(Rect.fromLTWH(0, 0, size.width, size.height)),
        facePath,
      ),
      bgPaint,
    );

    if (isFaceInPosition) {
      final glowPaint = Paint()
        ..color = Colors.greenAccent.withOpacity(0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8.0
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10);
      canvas.drawPath(facePath, glowPaint);
    }

    final borderPaint = Paint()
      ..color = isFaceInPosition ? Colors.green.shade500 : Colors.blueGrey.shade300
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0;
    canvas.drawPath(facePath, borderPaint);

    // Subtle horizontal scan line inside face oval
    canvas.save();
    canvas.clipPath(facePath);
    final lineY = frameRect.top + (frameRect.height * scanLineY);
    final linePaint = Paint()
      ..color = (isFaceInPosition ? Colors.greenAccent : Colors.lightBlueAccent)
          .withOpacity(0.6)
      ..strokeWidth = 2.0;
    canvas.drawLine(
      Offset(frameRect.left, lineY),
      Offset(frameRect.right, lineY),
      linePaint,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _DpjpFaceOverlayPainter oldDelegate) {
    return oldDelegate.isFaceInPosition != isFaceInPosition ||
        oldDelegate.scanLineY != scanLineY;
  }
}
