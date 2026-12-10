import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:rsia_employee_app/api/request.dart';
import 'package:rsia_employee_app/config/colors.dart';
import 'package:rsia_employee_app/utils/msg.dart';

class QRAttendanceScanPage extends StatefulWidget {
  const QRAttendanceScanPage({super.key});

  @override
  State<QRAttendanceScanPage> createState() => _QRAttendanceScanPageState();
}

class _QRAttendanceScanPageState extends State<QRAttendanceScanPage> {
  final MobileScannerController _scannerController = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    facing: CameraFacing.back,
    torchEnabled: false,
  );

  bool isLoading = false;
  bool isProcessing = false;
  bool isFlashOn = false;
  double _zoomScale = 0.0; // Normalized 0.0 (1x) .. 1.0 (max zoom)
  double _baseZoomScale = 0.0;

  void _handleAttendance(String qrCode) async {
    if (isProcessing) return;
    setState(() {
      isProcessing = true;
      isLoading = true;
    });

    try {
      await _scannerController.stop();
      var res =
          await Api().postData({'no_surat': qrCode}, '/undangan/kehadiran');
      var body = json.decode(res.body);

      if (!mounted) return;

      if (res.statusCode == 200) {
        String msg = 'Kehadiran berhasil dicatat';
        if (body['message'] is String && (body['message'] as String).isNotEmpty) {
          msg = body['message'];
        } else if (body['data'] is String && (body['data'] as String).isNotEmpty) {
          msg = body['data'];
        }
        Msg.success(context, msg);
        Navigator.pop(context, true);
      } else {
        String msg = 'Presensi gagal';
        if (body['message'] is String && (body['message'] as String).isNotEmpty) {
          msg = body['message'];
        }
        Msg.error(context, msg);
        await Future.delayed(const Duration(seconds: 2));
        if (mounted) {
          await _scannerController.start();
          if (_zoomScale > 0) {
            await _scannerController.setZoomScale(_zoomScale);
          }
          setState(() {
            isProcessing = false;
            isLoading = false;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        Msg.error(context, 'Gagal terhubung ke server');
        await Future.delayed(const Duration(seconds: 2));
        if (mounted) {
          await _scannerController.start();
          if (_zoomScale > 0) {
            await _scannerController.setZoomScale(_zoomScale);
          }
          setState(() {
            isProcessing = false;
            isLoading = false;
          });
        }
      }
    }
  }

  void _requestPermission() async {
    final status = await Permission.camera.status;
    if (status.isGranted) return;
    if (status.isPermanentlyDenied) {
      openAppSettings();
      return;
    }
    await [Permission.camera].request();
  }

  @override
  void initState() {
    super.initState();
    _requestPermission();
  }

  Future<void> _setZoom(double value) async {
    final clamped = value.clamp(0.0, 1.0);
    setState(() {
      _zoomScale = clamped;
    });
    try {
      await _scannerController.setZoomScale(clamped);
    } catch (_) {}
  }

  void _toggleFlashlight() async {
    try {
      await _scannerController.toggleTorch();
      setState(() {
        isFlashOn = !isFlashOn;
      });
    } catch (_) {}
  }

  void _flipCamera() async {
    try {
      await _scannerController.switchCamera();
      setState(() {
        _zoomScale = 0.0;
        isFlashOn = false;
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final scanArea = (MediaQuery.of(context).size.width < 400 ||
            MediaQuery.of(context).size.height < 400)
        ? 250.0
        : 300.0;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // Camera QR View with Pinch-to-Zoom
          GestureDetector(
            onScaleStart: (_) {
              _baseZoomScale = _zoomScale;
            },
            onScaleUpdate: (details) {
              if ((details.scale - 1.0).abs() > 0.02) {
                final next = _baseZoomScale + (details.scale - 1.0) * 0.45;
                _setZoom(next);
              }
            },
            child: MobileScanner(
              controller: _scannerController,
              onDetect: (capture) {
                if (isProcessing) return;
                for (final barcode in capture.barcodes) {
                  final code = barcode.rawValue;
                  if (code != null && code.isNotEmpty) {
                    _handleAttendance(code);
                    break;
                  }
                }
              },
            ),
          ),

          // Darkened Overlay with Rounded Corner Cutout
          IgnorePointer(
            child: CustomPaint(
              size: MediaQuery.of(context).size,
              painter: _ScannerOverlayPainter(
                cutOutSize: scanArea,
                borderColor: primaryColor,
              ),
            ),
          ),

          // Top Header & Back Button
          SafeArea(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  InkWell(
                    onTap: () => Navigator.pop(context),
                    borderRadius: BorderRadius.circular(50),
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.45),
                        shape: BoxShape.circle,
                        border:
                            Border.all(color: Colors.white.withOpacity(0.2)),
                      ),
                      child: const Icon(
                        Icons.arrow_back_ios_new_rounded,
                        color: Colors.white,
                        size: 18,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          "Scan Presensi Kehadiran",
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          "Arahkan kamera ke QR Code rapat",
                          style: TextStyle(
                            color: Colors.white.withOpacity(0.75),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Instruction Pill above scanning area
          Positioned(
            top: MediaQuery.of(context).padding.top + 68,
            left: 20,
            right: 20,
            child: Center(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.45),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: Colors.white.withOpacity(0.15)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.qr_code_scanner_rounded,
                        color: primaryColor, size: 16),
                    const SizedBox(width: 8),
                    const Text(
                      "Cubit layar atau geser zoom jika QR jauh",
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Bottom Zoom Controls + Controls Dock
          Positioned(
            bottom: MediaQuery.of(context).padding.bottom + 24,
            left: 20,
            right: 20,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Zoom Control Bar
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A).withOpacity(0.78),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: Colors.white.withOpacity(0.14)),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          GestureDetector(
                            onTap: () => _setZoom(_zoomScale - 0.15),
                            child: const Icon(Icons.zoom_out_rounded,
                                color: Colors.white70, size: 20),
                          ),
                          Expanded(
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                activeTrackColor: primaryColor,
                                inactiveTrackColor:
                                    Colors.white.withOpacity(0.2),
                                thumbColor: Colors.white,
                                overlayColor: primaryColor.withOpacity(0.2),
                                trackHeight: 3,
                                thumbShape: const RoundSliderThumbShape(
                                    enabledThumbRadius: 7),
                              ),
                              child: Slider(
                                value: _zoomScale,
                                min: 0.0,
                                max: 1.0,
                                onChanged: _setZoom,
                              ),
                            ),
                          ),
                          GestureDetector(
                            onTap: () => _setZoom(_zoomScale + 0.15),
                            child: const Icon(Icons.zoom_in_rounded,
                                color: Colors.white70, size: 20),
                          ),
                          const SizedBox(width: 8),
                          // Preset quick chips
                          _buildZoomPreset('1x', 0.0),
                          const SizedBox(width: 4),
                          _buildZoomPreset('2x', 0.35),
                          const SizedBox(width: 4),
                          _buildZoomPreset('3x', 0.70),
                        ],
                      ),
                    ],
                  ),
                ),

                // Torch & Flip Dock
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B).withOpacity(0.85),
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: Colors.white.withOpacity(0.12)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.3),
                        blurRadius: 20,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      // Torch / Flash button
                      InkWell(
                        onTap: _toggleFlashlight,
                        borderRadius: BorderRadius.circular(50),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: isFlashOn
                                    ? primaryColor
                                    : Colors.white.withOpacity(0.12),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                isFlashOn
                                    ? Icons.flash_on_rounded
                                    : Icons.flash_off_rounded,
                                color: isFlashOn ? Colors.black : Colors.white,
                                size: 22,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              isFlashOn ? "Lampu Nyala" : "Lampu Mati",
                              style: TextStyle(
                                color: isFlashOn
                                    ? primaryColor
                                    : Colors.white.withOpacity(0.7),
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),

                      Container(
                        width: 1,
                        height: 36,
                        color: Colors.white.withOpacity(0.15),
                      ),

                      // Flip Camera button
                      InkWell(
                        onTap: _flipCamera,
                        borderRadius: BorderRadius.circular(50),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Colors.white.withOpacity(0.12),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.flip_camera_ios_rounded,
                                color: Colors.white,
                                size: 22,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              "Putar Kamera",
                              style: TextStyle(
                                color: Colors.white.withOpacity(0.7),
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  "Presensi kehadiran tercatat otomatis setelah kode terbaca",
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.55),
                    fontSize: 11,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),

          // Loading Overlay during API verification
          if (isLoading)
            Container(
              color: Colors.black.withOpacity(0.75),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 28, vertical: 22),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: Colors.white.withOpacity(0.15)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.4),
                        blurRadius: 25,
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(
                        valueColor:
                            AlwaysStoppedAnimation<Color>(primaryColor),
                        strokeWidth: 3,
                      ),
                      const SizedBox(height: 18),
                      const Text(
                        "Memverifikasi Presensi...",
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        "Mohon tunggu sebentar",
                        style: TextStyle(
                          color: Colors.white.withOpacity(0.65),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildZoomPreset(String label, double targetScale) {
    final bool isActive = (_zoomScale - targetScale).abs() < 0.08;
    return GestureDetector(
      onTap: () => _setZoom(targetScale),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: isActive ? primaryColor : Colors.white.withOpacity(0.12),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isActive ? Colors.black : Colors.white,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _scannerController.dispose();
    super.dispose();
  }
}

class _ScannerOverlayPainter extends CustomPainter {
  final double cutOutSize;
  final Color borderColor;

  _ScannerOverlayPainter({
    required this.cutOutSize,
    required this.borderColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final double left = (size.width - cutOutSize) / 2;
    final double top = (size.height - cutOutSize) / 2 - 24;
    final Rect cutOutRect = Rect.fromLTWH(left, top, cutOutSize, cutOutSize);
    final RRect cutOutRRect =
        RRect.fromRectAndRadius(cutOutRect, const Radius.circular(24));

    // Darkened surround with transparent cutout
    final Path backgroundPath = Path()
      ..addRect(Rect.fromLTWH(0, 0, size.width, size.height))
      ..addRRect(cutOutRRect)
      ..fillType = PathFillType.evenOdd;

    canvas.drawPath(
      backgroundPath,
      Paint()..color = Colors.black.withOpacity(0.62),
    );

    // Corner brackets
    final Paint cornerPaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5.5
      ..strokeCap = StrokeCap.round;

    const double r = 24.0;
    const double len = 36.0;

    // Top-left
    canvas.drawPath(
      Path()
        ..moveTo(left, top + len)
        ..lineTo(left, top + r)
        ..arcToPoint(Offset(left + r, top), radius: const Radius.circular(r))
        ..lineTo(left + len, top),
      cornerPaint,
    );
    // Top-right
    canvas.drawPath(
      Path()
        ..moveTo(left + cutOutSize - len, top)
        ..lineTo(left + cutOutSize - r, top)
        ..arcToPoint(Offset(left + cutOutSize, top + r),
            radius: const Radius.circular(r))
        ..lineTo(left + cutOutSize, top + len),
      cornerPaint,
    );
    // Bottom-right
    canvas.drawPath(
      Path()
        ..moveTo(left + cutOutSize, top + cutOutSize - len)
        ..lineTo(left + cutOutSize, top + cutOutSize - r)
        ..arcToPoint(Offset(left + cutOutSize - r, top + cutOutSize),
            radius: const Radius.circular(r))
        ..lineTo(left + cutOutSize - len, top + cutOutSize),
      cornerPaint,
    );
    // Bottom-left
    canvas.drawPath(
      Path()
        ..moveTo(left + len, top + cutOutSize)
        ..lineTo(left + r, top + cutOutSize)
        ..arcToPoint(Offset(left, top + cutOutSize - r),
            radius: const Radius.circular(r))
        ..lineTo(left, top + cutOutSize - len),
      cornerPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _ScannerOverlayPainter oldDelegate) {
    return oldDelegate.cutOutSize != cutOutSize ||
        oldDelegate.borderColor != borderColor;
  }
}
