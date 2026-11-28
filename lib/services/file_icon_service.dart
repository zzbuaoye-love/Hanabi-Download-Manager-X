import 'dart:io';
import 'dart:ffi';
import 'dart:ui' as ui;
import 'dart:async';
import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';
import 'package:flutter/foundation.dart' show Uint8List;

class FileIconService {
  static final FileIconService _instance = FileIconService._internal();
  factory FileIconService() => _instance;
  FileIconService._internal();

  final Map<String, Uint8List> _iconCache = {};
  final Map<String, Future<Uint8List?>> _pendingExtractions = {};

  static const Set<String> _perFileIconExtensions = <String>{
    'exe',
    'ico',
    'lnk',
    'scr',
    'cur',
    'ani',
  };

  String _cacheKey({required String fileName, String? filePath}) {
    final ext = _getExtension(
      (filePath != null && filePath.isNotEmpty) ? filePath : fileName,
    );
    if (_perFileIconExtensions.contains(ext) &&
        filePath != null &&
        filePath.trim().isNotEmpty) {
      return 'file:${filePath.trim().toLowerCase()}';
    }
    return ext.isEmpty ? '' : 'ext:$ext';
  }

  /// 同步命中内存缓存，避免已缓存文件图标在首帧进入 loading 态并触发二次 setState 动画
  Uint8List? peekCachedIcon({required String fileName, String? filePath}) {
    if (!Platform.isWindows) return null;
    final key = _cacheKey(fileName: fileName, filePath: filePath);
    if (key.isEmpty) return null;
    return _iconCache[key] ?? _iconCache[_getExtension(fileName)];
  }

  /// 根据文件扩展名获取系统图标
  Future<Uint8List?> getIconByExtension(String extension) async {
    if (!Platform.isWindows) {
      return null;
    }

    final ext = extension.toLowerCase();
    if (ext.isEmpty) return null;
    final key = 'ext:$ext';

    final cached = _iconCache[key] ?? _iconCache[ext];
    if (cached != null) {
      return cached;
    }

    return _pendingExtractions.putIfAbsent(key, () async {
      try {
        final iconData = await _extractIconByExtension(ext);
        if (iconData != null) {
          _iconCache[key] = iconData;
          _iconCache[ext] = iconData;
        }
        return iconData;
      } catch (e) {
        debugPrint('提取图标失败: $e');
        return null;
      } finally {
        _pendingExtractions.remove(key);
      }
    });
  }

  /// 根据文件路径获取系统图标（普通格式直接复用扩展名缓存，避免同步磁盘 stat 与重复 GDI 提取）
  Future<Uint8List?> getIconFromFile(String filePath) async {
    if (!Platform.isWindows) {
      return null;
    }

    final ext = _getExtension(filePath);
    if (!_perFileIconExtensions.contains(ext)) {
      return getIconByExtension(ext);
    }

    final key = 'file:${filePath.trim().toLowerCase()}';
    final cached = _iconCache[key];
    if (cached != null) {
      return cached;
    }

    return _pendingExtractions.putIfAbsent(key, () async {
      try {
        final exists = await File(filePath).exists();
        if (!exists) {
          return getIconByExtension(ext);
        }
        final iconData = await _extractIconFromFile(filePath);
        if (iconData != null) {
          _iconCache[key] = iconData;
        }
        return iconData ?? await getIconByExtension(ext);
      } catch (e) {
        debugPrint('从文件提取图标失败: $e');
        return null;
      } finally {
        _pendingExtractions.remove(key);
      }
    });
  }

  String _getExtension(String fileName) {
    final parts = fileName.split('.');
    if (parts.length > 1) {
      return parts.last.toLowerCase();
    }
    return '';
  }

  /// 清除缓存
  void clearCache() {
    _iconCache.clear();
  }

  /// 从扩展名提取图标
  Future<Uint8List?> _extractIconByExtension(String extension) async {
    return _extractIcon('.$extension');
  }

  /// 从文件路径提取图标
  Future<Uint8List?> _extractIconFromFile(String filePath) async {
    return _extractIcon(filePath);
  }

  /// 提取图标的核心方法
  Future<Uint8List?> _extractIcon(String path) async {
    try {
      final pathPtr = path.toNativeUtf16();
      final shFileInfo = calloc<SHFILEINFO>();

      try {
        // 获取文件信息和图标
        final result = SHGetFileInfo(
          PCWSTR(pathPtr),
          FILE_ATTRIBUTE_NORMAL,
          shFileInfo,
          sizeOf<SHFILEINFO>(),
          SHGFI_ICON | SHGFI_LARGEICON | SHGFI_USEFILEATTRIBUTES,
        );

        if (result == 0) {
          return null;
        }

        final hIcon = shFileInfo.ref.hIcon;
        if (hIcon.address == 0) {
          return null;
        }

        // 获取图标信息
        final iconInfo = calloc<ICONINFO>();
        if (GetIconInfo(hIcon, iconInfo).value == false) {
          DestroyIcon(hIcon);
          return null;
        }

        // 获取位图句柄
        final hBitmap = iconInfo.ref.hbmColor;
        if (hBitmap.address == 0) {
          if (iconInfo.ref.hbmMask.address != 0) {
            DeleteObject(HGDIOBJ(iconInfo.ref.hbmMask));
          }
          DestroyIcon(hIcon);
          calloc.free(iconInfo);
          return null;
        }

        // 获取位图信息
        final bitmap = calloc<BITMAP>();
        if (GetObject(HGDIOBJ(hBitmap), sizeOf<BITMAP>(), bitmap) == 0) {
          if (iconInfo.ref.hbmColor.address != 0) DeleteObject(HGDIOBJ(iconInfo.ref.hbmColor));
          if (iconInfo.ref.hbmMask.address != 0) DeleteObject(HGDIOBJ(iconInfo.ref.hbmMask));
          DestroyIcon(hIcon);
          calloc.free(iconInfo);
          calloc.free(bitmap);
          return null;
        }

        final width = bitmap.ref.bmWidth;
        final height = bitmap.ref.bmHeight;

        if (width <= 0 || height <= 0) {
          if (iconInfo.ref.hbmColor.address != 0) DeleteObject(HGDIOBJ(iconInfo.ref.hbmColor));
          if (iconInfo.ref.hbmMask.address != 0) DeleteObject(HGDIOBJ(iconInfo.ref.hbmMask));
          DestroyIcon(hIcon);
          calloc.free(iconInfo);
          calloc.free(bitmap);
          return null;
        }

        // 创建设备上下文
        final hdcScreen = GetDC(HWND(Pointer.fromAddress(0)));
        final hdcMem = CreateCompatibleDC(hdcScreen);

        // 创建 DIB Section
        final bmi = calloc<BITMAPINFO>();
        bmi.ref.bmiHeader.biSize = sizeOf<BITMAPINFOHEADER>();
        bmi.ref.bmiHeader.biWidth = width;
        bmi.ref.bmiHeader.biHeight = -height; // 负值表示自顶向下
        bmi.ref.bmiHeader.biPlanes = 1;
        bmi.ref.bmiHeader.biBitCount = 32;
        bmi.ref.bmiHeader.biCompression = BI_RGB;

        final ppvBits = calloc<Pointer<Uint32>>();
        final hDib = CreateDIBSection(
          hdcMem,
          bmi,
          DIB_RGB_COLORS,
          ppvBits.cast(),
          HANDLE(Pointer.fromAddress(0)),
          0,
        );

        if (hDib.value.address == 0) {
          ReleaseDC(HWND(Pointer.fromAddress(0)), hdcScreen);
          DeleteDC(hdcMem);
          if (iconInfo.ref.hbmColor.address != 0) DeleteObject(HGDIOBJ(iconInfo.ref.hbmColor));
          if (iconInfo.ref.hbmMask.address != 0) DeleteObject(HGDIOBJ(iconInfo.ref.hbmMask));
          DestroyIcon(hIcon);
          calloc.free(bmi);
          calloc.free(ppvBits);
          calloc.free(iconInfo);
          calloc.free(bitmap);
          return null;
        }

        final hOldBitmap = SelectObject(hdcMem, HGDIOBJ(Pointer.fromAddress(hDib.value.address)));

        // 绘制图标到 DIB
        DrawIcon(hdcMem, 0, 0, hIcon);

        // 读取像素数据
        final pixelCount = width * height;
        final pixelData = Uint8List(pixelCount * 4);

        final pixels = ppvBits.value;
        for (var i = 0; i < pixelCount; i++) {
          final pixel = pixels[i];
          final offset = i * 4;
          // BGRA -> RGBA
          pixelData[offset + 0] = (pixel >> 16) & 0xFF; // R
          pixelData[offset + 1] = (pixel >> 8) & 0xFF;  // G
          pixelData[offset + 2] = pixel & 0xFF;         // B
          pixelData[offset + 3] = (pixel >> 24) & 0xFF; // A
        }

        // 清理资源
        SelectObject(hdcMem, hOldBitmap);
        DeleteObject(HGDIOBJ(Pointer.fromAddress(hDib.value.address)));
        DeleteDC(hdcMem);
        ReleaseDC(HWND(Pointer.fromAddress(0)), hdcScreen);
        if (iconInfo.ref.hbmColor.address != 0) DeleteObject(HGDIOBJ(iconInfo.ref.hbmColor));
        if (iconInfo.ref.hbmMask.address != 0) DeleteObject(HGDIOBJ(iconInfo.ref.hbmMask));
        DestroyIcon(hIcon);
        calloc.free(bmi);
        calloc.free(ppvBits);
        calloc.free(iconInfo);
        calloc.free(bitmap);

        // 将 RGBA 数据编码为 PNG
        return _encodeToPng(pixelData, width, height);
      } finally {
        calloc.free(pathPtr);
        calloc.free(shFileInfo);
      }
    } catch (e) {
      debugPrint('提取图标异常: $e');
      return null;
    }
  }

  /// 将 RGBA 数据编码为 PNG
  Future<Uint8List?> _encodeToPng(Uint8List rgba, int width, int height) async {
    try {
      // 使用 Flutter 的 ui.decodeImageFromPixels 来创建图像
      final completer = Completer<ui.Image>();
      
      ui.decodeImageFromPixels(
        rgba,
        width,
        height,
        ui.PixelFormat.rgba8888,
        (ui.Image image) {
          completer.complete(image);
        },
      );
      
      final image = await completer.future;
      
      // 将图像编码为 PNG
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      
      if (byteData != null) {
        return byteData.buffer.asUint8List();
      }
      
      return null;
    } catch (e) {
      debugPrint('编码 PNG 失败: $e');
      return null;
    }
  }

  void debugPrint(String message) {
    if (Platform.isWindows) {
      print('[FileIconService] $message');
    }
  }
}
