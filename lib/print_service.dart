import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

enum PrintBrand {
  wifi,   // FAZLAKA WIFI
  pay,    // FAZLAKA PAY
  center, // FAZLAKA CENTER
}

class PrintService {
  static const double paperWidthPx = 384; // عرض ورق 58mm الحراري بالبكسل

  /// رسم لوجو Fazlaka الخطي المزخرف أعلى الإيصال
  void _drawFazlakaLogo(Canvas canvas, double centerX, double topY) {
    final frameRect = Rect.fromCenter(
      center: Offset(centerX, topY + 26),
      width: 240,
      height: 44,
    );

    final borderPaint = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    canvas.drawRRect(
      RRect.fromRectAndRadius(frameRect, const Radius.circular(10)),
      borderPaint,
    );

    final innerRect = frameRect.deflate(4);
    canvas.drawRRect(
      RRect.fromRectAndRadius(innerRect, const Radius.circular(7)),
      Paint()
        ..color = Colors.black
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );

    _drawText(
      canvas,
      text: '~ Fazlaka ~',
      centerX: centerX,
      y: topY + 12,
      fontSize: 22,
      fontWeight: FontWeight.w800,
      fontStyle: FontStyle.italic,
    );
  }

  /// رسم خط فاصل متقطع أو متصل بعرض الإيصال
  void _drawDivider(Canvas canvas, double y, {bool dashed = true}) {
    final paint = Paint()
      ..color = Colors.black
      ..strokeWidth = 1.5;

    if (!dashed) {
      canvas.drawLine(Offset(12, y), Offset(paperWidthPx - 12, y), paint);
      return;
    }

    double x = 12;
    const double dashWidth = 8;
    const double gapWidth = 5;
    while (x < paperWidthPx - 12) {
      final endX = (x + dashWidth).clamp(12.0, paperWidthPx - 12);
      canvas.drawLine(Offset(x, y), Offset(endX, y), paint);
      x += dashWidth + gapWidth;
    }
  }

  /// رسم نص عربي أو إنجليزي متمركز أو محاذى
  void _drawText(
    Canvas canvas, {
    required String text,
    required double centerX,
    required double y,
    double fontSize = 18,
    FontWeight fontWeight = FontWeight.w600,
    FontStyle fontStyle = FontStyle.normal,
    double? maxWidth,
  }) {
    final span = TextSpan(
      text: text,
      style: TextStyle(
        color: Colors.black,
        fontSize: fontSize,
        fontWeight: fontWeight,
        fontStyle: fontStyle,
      ),
    );
    final tp = TextPainter(
      text: span,
      textAlign: TextAlign.center,
      textDirection: TextDirection.rtl,
      maxLines: 3,
    )..layout(maxWidth: maxWidth ?? (paperWidthPx - 24));

    tp.paint(canvas, Offset(centerX - (tp.width / 2), y));
  }

  String _brandTitle(PrintBrand brand) {
    switch (brand) {
      case PrintBrand.wifi:
        return 'FAZLAKA WIFI';
      case PrintBrand.pay:
        return 'FAZLAKA PAY';
      case PrintBrand.center:
        return 'FAZLAKA CENTER';
    }
  }

  /// بناء صورة كارت ميكروتك 7 أرقام بدون باسورد (كارت بكارت افتراضياً)
  Future<Uint8List> buildWifiCardImage({
    required String cardCode,
    String packageLabel = '2 جيجا',
    required String priceLabel,
    String validityLabel = '3 أيام',
    String phones = '01016620065 - 01141418040',
  }) async {
    const double height = 350;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, paperWidthPx, height));

    canvas.drawRect(
      const Rect.fromLTWH(0, 0, paperWidthPx, height),
      Paint()..color = Colors.white,
    );

    const double cx = paperWidthPx / 2;
    double y = 10;

    _drawFazlakaLogo(canvas, cx, y);
    y += 60;

    _drawText(
      canvas,
      text: _brandTitle(PrintBrand.wifi),
      centerX: cx,
      y: y,
      fontSize: 21,
      fontWeight: FontWeight.w900,
    );
    y += 28;

    _drawText(
      canvas,
      text: phones,
      centerX: cx,
      y: y,
      fontSize: 13,
      fontWeight: FontWeight.w600,
    );
    y += 24;

    _drawDivider(canvas, y);
    y += 10;

    _drawText(
      canvas,
      text: 'رقم الكارت',
      centerX: cx,
      y: y,
      fontSize: 16,
      fontWeight: FontWeight.w700,
    );
    y += 24;

    // إطار بارز لرقم الكارت المكون من 7 أرقام
    final codeBox = Rect.fromCenter(
      center: Offset(cx, y + 26),
      width: paperWidthPx - 36,
      height: 50,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(codeBox, const Radius.circular(8)),
      Paint()
        ..color = Colors.black
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
    _drawText(
      canvas,
      text: cardCode,
      centerX: cx,
      y: y + 11,
      fontSize: 30,
      fontWeight: FontWeight.w900,
    );
    y += 64;

    _drawDivider(canvas, y);
    y += 12;

    // السعر في النص بين الباقة والصلاحية
    _drawText(
      canvas,
      text: 'الباقة: $packageLabel  |  السعر: $priceLabel  |  الصلاحية: $validityLabel',
      centerX: cx,
      y: y,
      fontSize: 14,
      fontWeight: FontWeight.w700,
    );
    y += 32;

    _drawText(
      canvas,
      text: 'شكراً لاستخدامك FAZLAKA WIFI',
      centerX: cx,
      y: y,
      fontSize: 14,
      fontWeight: FontWeight.w600,
    );

    final picture = recorder.endRecording();
    final uiImage = await picture.toImage(paperWidthPx.toInt(), height.toInt());
    final byteData = await uiImage.toByteData(format: ui.ImageByteFormat.png);
    return byteData!.buffer.asUint8List();
  }

  /// بناء إيصال FAZLAKA PAY (محافظ / مكن) أو FAZLAKA CENTER (منتجات)
  Future<Uint8List> buildReceiptImage({
    required PrintBrand brand,
    required String operationTitle,
    String? accountOrItem,
    required String totalAmount,
    required String paidSummary,
    required String remainingAmount,
    String? extraNote,
  }) async {
    assert(brand != PrintBrand.wifi, 'استخدم buildWifiCardImage لكروت الواي فاي');

    const double height = 360;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, paperWidthPx, height));

    canvas.drawRect(
      const Rect.fromLTWH(0, 0, paperWidthPx, height),
      Paint()..color = Colors.white,
    );

    const double cx = paperWidthPx / 2;
    double y = 10;

    _drawFazlakaLogo(canvas, cx, y);
    y += 60;

    _drawText(
      canvas,
      text: _brandTitle(brand),
      centerX: cx,
      y: y,
      fontSize: 21,
      fontWeight: FontWeight.w900,
    );
    y += 28;

    final now = DateTime.now();
    final stamp =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}  '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    _drawText(
      canvas,
      text: 'التاريخ: $stamp',
      centerX: cx,
      y: y,
      fontSize: 13,
      fontWeight: FontWeight.w600,
    );
    y += 24;

    _drawDivider(canvas, y);
    y += 12;

    _drawText(
      canvas,
      text: operationTitle,
      centerX: cx,
      y: y,
      fontSize: 17,
      fontWeight: FontWeight.w800,
    );
    y += 26;

    if (accountOrItem != null && accountOrItem.trim().isNotEmpty) {
      _drawText(
        canvas,
        text: accountOrItem.trim(),
        centerX: cx,
        y: y,
        fontSize: 15,
        fontWeight: FontWeight.w700,
      );
      y += 24;
    }

    _drawText(
      canvas,
      text: 'الإجمالي: $totalAmount',
      centerX: cx,
      y: y,
      fontSize: 17,
      fontWeight: FontWeight.w900,
    );
    y += 26;

    _drawText(
      canvas,
      text: paidSummary,
      centerX: cx,
      y: y,
      fontSize: 14,
      fontWeight: FontWeight.w700,
    );
    y += 22;

    _drawText(
      canvas,
      text: 'المتبقي / آجل: $remainingAmount',
      centerX: cx,
      y: y,
      fontSize: 14,
      fontWeight: FontWeight.w800,
    );
    y += 24;

    if (extraNote != null && extraNote.trim().isNotEmpty) {
      _drawText(
        canvas,
        text: extraNote.trim(),
        centerX: cx,
        y: y,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      );
      y += 22;
    }

    _drawDivider(canvas, y);
    y += 10;

    _drawText(
      canvas,
      text: 'شكراً لاستخدامك ${_brandTitle(brand)}',
      centerX: cx,
      y: y,
      fontSize: 14,
      fontWeight: FontWeight.w700,
    );

    final picture = recorder.endRecording();
    final uiImage = await picture.toImage(paperWidthPx.toInt(), height.toInt());
    final byteData = await uiImage.toByteData(format: ui.ImageByteFormat.png);
    return byteData!.buffer.asUint8List();
  }

  /// تحويل صورة PNG إلى بايتات ESC/POS Raster جاهزة للإرسال للطابعة الحرارية 58mm
  List<int> encodeRasterEscPos(Uint8List pngBytes) {
    final decoded = img.decodeImage(pngBytes);
    if (decoded == null) return [];

    final resized = img.copyResize(decoded, width: paperWidthPx.toInt());
    final int widthBytes = (resized.width + 7) ~/ 8;
    final List<int> bytes = [];

    // تهيئة الطابعة
    bytes.addAll([0x1B, 0x40]);

    for (int y = 0; y < resized.height; y++) {
      final List<int> rowBytes = List<int>.filled(widthBytes, 0);
      for (int x = 0; x < resized.width; x++) {
        final pixel = resized.getPixel(x, y);
        final lum = img.getLuminance(pixel);
        if (lum < 150) {
          rowBytes[x >> 3] |= (0x80 >> (x & 7));
        }
      }
      // أمر طباعة سطر نقطي GS v 0
      bytes.addAll([
        0x1D,
        0x76,
        0x30,
        0x00,
        widthBytes & 0xFF,
        (widthBytes >> 8) & 0xFF,
        1,
        0,
      ]);
      bytes.addAll(rowBytes);
    }

    // تغذية الورق وتقديمه للقطع
    bytes.addAll([0x1B, 0x64, 0x04]);
    return bytes;
  }
}
