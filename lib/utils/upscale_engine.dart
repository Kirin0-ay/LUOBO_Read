import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

typedef _UpscaleProgressNative =
    ffi.Int32 Function(ffi.Pointer<ffi.Void>, ffi.Int32, ffi.Int32);

const int _ajiImgCancelled = -4;
const String _upscaleCancelFlagPrefix = 'luobo_upscale_cancel_';

String upscaleCancelFlagPath(int token) =>
    p.join(Directory.systemTemp.path, '$_upscaleCancelFlagPrefix$token.flag');

/// 在后台 isolate 中常驻的 aji.dll（DirectML/CUDA）超分引擎。
///
/// 直接通过 `dart:ffi` 调用 `aji_image.h` 的 C ABI：
/// `aji_img_create` / `aji_img_load` / `aji_img_upscale`，
/// 不依赖任何外部进程或本地 HTTP 服务。
///
/// 输入为 RGBA8888 像素，输出为 RGB（彩色）或灰度（黑白）字节。
class UpscalePixels {
  UpscalePixels({
    required this.bytes,
    required this.width,
    required this.height,
    required this.gray,
  });

  final Uint8List bytes;
  final int width;
  final int height;
  final bool gray;
}

/// 后台 isolate 入口。
@pragma('vm:entry-point')
void upscaleWorkerMain(SendPort mainSend) {
  final port = ReceivePort();
  mainSend.send(port.sendPort);
  _FfiEngine? engine;
  String? initError;

  port.listen((message) {
    if (message is String) {
      if (message == 'dispose') {
        engine?.dispose();
        engine = null;
        initError = null;
        mainSend.send('disposed');
        port.close();
      }
      return;
    }
    final list = message as List;
    final id = list[0] as int;
    try {
      final data = list[1] as TransferableTypedData;
      final width = list[2] as int;
      final height = list[3] as int;
      final rgba = data.materialize().asUint8List();
      if (engine == null) {
        if (initError != null) {
          mainSend.send([id, null, 0, 0, false, initError]);
          return;
        }
        try {
          engine = _FfiEngine();
        } catch (e) {
          initError = '$e';
          mainSend.send([id, null, 0, 0, false, initError]);
          return;
        }
      }
      final cancelToken = list.length > 4 && list[4] is int
          ? list[4] as int
          : null;
      final result = engine!.upscaleRgba(
        rgba,
        width,
        height,
        cancelToken: cancelToken,
      );
      if (result == null) {
        mainSend.send([id, null, 0, 0, false, 'cancelled']);
        return;
      }
      mainSend.send([
        id,
        TransferableTypedData.fromList([result.bytes]),
        result.width,
        result.height,
        result.gray,
        null,
      ]);
    } catch (e, st) {
      mainSend.send([id, null, 0, 0, false, '$e\n$st']);
    }
  });
}

// ---- aji_image.h C ABI -------------------------------------------------------

const int _ajiImageApiVersion = 1;
const int _ajiImgTensorRt = 1;
const int _ajiImgDirectMl = 2;
const int _ajiImgVulkan = 4;

final class _AjiImgDevice extends ffi.Struct {
  @ffi.Uint64()
  external int id;

  @ffi.Array(128)
  external ffi.Array<ffi.Uint8> name;

  @ffi.Uint64()
  external int vramBytes;

  @ffi.Int32()
  external int smMajor;

  @ffi.Int32()
  external int smMinor;
}

final class _AjiCreateParams extends ffi.Struct {
  @ffi.Uint32()
  external int apiVersion;

  @ffi.Int32()
  external int backend;

  @ffi.Uint64()
  external int deviceId;

  external ffi.Pointer<ffi.Uint8> cacheDir;
  external ffi.Pointer<ffi.Uint8> trtexec;
  external ffi.Pointer<ffi.Uint8> trtexecEnv;
  external ffi.Pointer<ffi.Void> log;
  external ffi.Pointer<ffi.Void> logOpaque;
}

final class _AjiModelParams extends ffi.Struct {
  external ffi.Pointer<ffi.Uint8> onnxPath;

  @ffi.Int32()
  external int tileW;

  @ffi.Int32()
  external int tileH;

  @ffi.Int32()
  external int overlap;

  @ffi.Int32()
  external int flags;
}

final class _AjiModelInfo extends ffi.Struct {
  @ffi.Int32()
  external int scale;

  @ffi.Int32()
  external int inChannels;

  @ffi.Int32()
  external int outChannels;

  @ffi.Int32()
  external int tileW;

  @ffi.Int32()
  external int tileH;

  @ffi.Int32()
  external int overlap;
}

final class _AjiImgBuffer extends ffi.Struct {
  @ffi.Int32()
  external int width;

  @ffi.Int32()
  external int height;

  @ffi.Int32()
  external int channels;

  @ffi.IntPtr()
  external int stride;

  external ffi.Pointer<ffi.Uint8> data;
}

final class _LoadedModel {
  _LoadedModel(this.handle, this.info);
  final ffi.Pointer<ffi.Void> handle;
  final _ModelInfo info;
}

class _ModelInfo {
  _ModelInfo(this.scale, this.inChannels, this.outChannels);
  final int scale;
  final int inChannels;
  final int outChannels;
}

class _FfiEngine {
  _FfiEngine() {
    _init();
  }

  static const int _grayThreshold = 12;
  static const List<(int, String)> _heightBuckets = [
    (1250, '1200p'),
    (1350, '1300p'),
    (1450, '1400p'),
    (1550, '1500p'),
    (1760, '1600p'),
    (1984, '1920p'),
    (1 << 30, '2048p'),
  ];

  // ucrt malloc/free，避免额外依赖 package:ffi。
  late final ffi.Pointer<ffi.Void> Function(int) _malloc;
  late final void Function(ffi.Pointer<ffi.Void>) _free;
  late final int Function(ffi.Pointer<ffi.Uint16>) _setDllDirectory;

  ffi.Pointer<ffi.Void> _ctx = ffi.nullptr;
  int _backend = 0;

  // bound symbols
  late final int Function(int, ffi.Pointer<_AjiImgDevice>, int) _enumDevices;
  late final ffi.Pointer<ffi.Void> Function(
    ffi.Pointer<_AjiCreateParams>,
    ffi.Pointer<ffi.Uint8>,
    int,
  )
  _create;
  late final ffi.Pointer<ffi.Void> Function(
    ffi.Pointer<ffi.Void>,
    ffi.Pointer<_AjiModelParams>,
  )
  _load;
  late final int Function(ffi.Pointer<ffi.Void>, ffi.Pointer<_AjiModelInfo>)
  _modelInfoGet;
  late final int Function(
    ffi.Pointer<ffi.Void>,
    ffi.Pointer<_AjiImgBuffer>,
    ffi.Pointer<_AjiImgBuffer>,
    ffi.Pointer<ffi.NativeFunction<_UpscaleProgressNative>>,
    ffi.Pointer<ffi.Void>,
  )
  _upscale;
  late final ffi.Pointer<ffi.Uint8> Function(ffi.Pointer<ffi.Void>) _lastError;
  late final void Function(ffi.Pointer<ffi.Void>) _release;
  late final void Function(ffi.Pointer<ffi.Void>) _destroy;

  final Map<String, _LoadedModel> _models = {};
  final Map<String, String> _slotPaths = {};
  List<String>? _modelPaths;

  void _init() {
    final ucrt = ffi.DynamicLibrary.open('ucrtbase.dll');
    _malloc = ucrt
        .lookupFunction<
          ffi.Pointer<ffi.Void> Function(ffi.Size),
          ffi.Pointer<ffi.Void> Function(int)
        >('malloc');
    _free = ucrt
        .lookupFunction<
          ffi.Void Function(ffi.Pointer<ffi.Void>),
          void Function(ffi.Pointer<ffi.Void>)
        >('free');
    final kernel32 = ffi.DynamicLibrary.open('kernel32.dll');
    _setDllDirectory = kernel32
        .lookupFunction<
          ffi.Int32 Function(ffi.Pointer<ffi.Uint16>),
          int Function(ffi.Pointer<ffi.Uint16>)
        >('SetDllDirectoryW');

    final dir = _resolveInferenceDir();
    _callSetDllDirectory(dir);
    final ajiPath = p.join(dir, 'aji.dll');
    final lib = ffi.DynamicLibrary.open(ajiPath);
    _bind(lib);

    final paramsPtr = _malloc(
      ffi.sizeOf<_AjiCreateParams>(),
    ).cast<_AjiCreateParams>();
    final errPtr = _malloc(512).cast<ffi.Uint8>();
    String lastError = '没有可用的 GPU 后端（TensorRT / Vulkan / DirectML 都不可用）';
    try {
      for (final backend in [_ajiImgTensorRt, _ajiImgDirectMl, _ajiImgVulkan]) {
        if (_enumDevices(backend, ffi.nullptr, 0) <= 0) continue;
        paramsPtr.ref
          ..apiVersion = _ajiImageApiVersion
          ..backend = backend
          ..deviceId = 0
          ..cacheDir = ffi.nullptr
          ..trtexec = ffi.nullptr
          ..trtexecEnv = ffi.nullptr
          ..log = ffi.nullptr
          ..logOpaque = ffi.nullptr;
        final ctx = _create(paramsPtr, errPtr, 512);
        if (ctx != ffi.nullptr) {
          _ctx = ctx;
          _backend = backend;
          break;
        }
        final msg = _readCString(errPtr, 512);
        lastError = 'aji_img_create 失败: $msg';
      }
      if (_ctx == ffi.nullptr) {
        throw StateError(lastError);
      }
    } finally {
      _free(paramsPtr.cast());
      _free(errPtr.cast());
    }
  }

  void _bind(ffi.DynamicLibrary lib) {
    _enumDevices = lib
        .lookupFunction<
          ffi.Int32 Function(ffi.Int32, ffi.Pointer<_AjiImgDevice>, ffi.Int32),
          int Function(int, ffi.Pointer<_AjiImgDevice>, int)
        >('aji_img_enum_devices');
    _create = lib
        .lookupFunction<
          ffi.Pointer<ffi.Void> Function(
            ffi.Pointer<_AjiCreateParams>,
            ffi.Pointer<ffi.Uint8>,
            ffi.Size,
          ),
          ffi.Pointer<ffi.Void> Function(
            ffi.Pointer<_AjiCreateParams>,
            ffi.Pointer<ffi.Uint8>,
            int,
          )
        >('aji_img_create');
    _load = lib
        .lookupFunction<
          ffi.Pointer<ffi.Void> Function(
            ffi.Pointer<ffi.Void>,
            ffi.Pointer<_AjiModelParams>,
          ),
          ffi.Pointer<ffi.Void> Function(
            ffi.Pointer<ffi.Void>,
            ffi.Pointer<_AjiModelParams>,
          )
        >('aji_img_load');
    _modelInfoGet = lib
        .lookupFunction<
          ffi.Int32 Function(ffi.Pointer<ffi.Void>, ffi.Pointer<_AjiModelInfo>),
          int Function(ffi.Pointer<ffi.Void>, ffi.Pointer<_AjiModelInfo>)
        >('aji_img_model_info_get');
    _upscale = lib
        .lookupFunction<
          ffi.Int32 Function(
            ffi.Pointer<ffi.Void>,
            ffi.Pointer<_AjiImgBuffer>,
            ffi.Pointer<_AjiImgBuffer>,
            ffi.Pointer<ffi.NativeFunction<_UpscaleProgressNative>>,
            ffi.Pointer<ffi.Void>,
          ),
          int Function(
            ffi.Pointer<ffi.Void>,
            ffi.Pointer<_AjiImgBuffer>,
            ffi.Pointer<_AjiImgBuffer>,
            ffi.Pointer<ffi.NativeFunction<_UpscaleProgressNative>>,
            ffi.Pointer<ffi.Void>,
          )
        >('aji_img_upscale');
    _lastError = lib
        .lookupFunction<
          ffi.Pointer<ffi.Uint8> Function(ffi.Pointer<ffi.Void>),
          ffi.Pointer<ffi.Uint8> Function(ffi.Pointer<ffi.Void>)
        >('aji_img_last_error');
    _release = lib
        .lookupFunction<
          ffi.Void Function(ffi.Pointer<ffi.Void>),
          void Function(ffi.Pointer<ffi.Void>)
        >('aji_img_release');
    _destroy = lib
        .lookupFunction<
          ffi.Void Function(ffi.Pointer<ffi.Void>),
          void Function(ffi.Pointer<ffi.Void>)
        >('aji_img_destroy');
  }

  void dispose() {
    if (_ctx == ffi.nullptr && _models.isEmpty) return;
    final holder = _malloc(ffi.sizeOf<ffi.Uint64>()).cast<ffi.Uint64>();
    try {
      for (final model in _models.values) {
        holder.value = model.handle.address;
        _release(holder.cast<ffi.Void>());
      }
      _models.clear();
      _slotPaths.clear();
      if (_ctx != ffi.nullptr) {
        holder.value = _ctx.address;
        _destroy(holder.cast<ffi.Void>());
        _ctx = ffi.nullptr;
      }
    } finally {
      _free(holder.cast<ffi.Void>());
    }
    _modelPaths = null;
  }

  void _callSetDllDirectory(String dir) {
    final units = <int>[...dir.codeUnits, 0];
    final ptr = _malloc(units.length * 2).cast<ffi.Uint16>();
    try {
      ptr.asTypedList(units.length).setAll(0, units);
      _setDllDirectory(ptr);
    } finally {
      _free(ptr.cast());
    }
  }

  String _resolveInferenceDir() {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final env = Platform.environment;
    final candidates = <String?>[
      env['AJI_DIR'],
      p.join(exeDir, 'inference'),
      r'E:\MangaJaNaiConverterGui\inference',
      r'C:\Program Files\MangaJaNaiConverterGui\inference',
    ];
    for (final c in candidates) {
      if (c != null &&
          c.isNotEmpty &&
          File(p.join(c, 'aji.dll')).existsSync()) {
        return c;
      }
    }
    throw StateError('找不到 aji.dll（放置在 exe 同目录的 inference 文件夹，或设置 AJI_DIR）');
  }

  String _readCString(ffi.Pointer<ffi.Uint8> ptr, int maxLen) {
    if (ptr == ffi.nullptr) return '';
    final list = <int>[];
    for (var i = 0; i < maxLen; i++) {
      final b = ptr[i];
      if (b == 0) break;
      list.add(b);
    }
    return String.fromCharCodes(list);
  }

  String _lastErrorText() => _readCString(_lastError(_ctx), 1024);

  String _resolveModelsDir() {
    final env = Platform.environment;
    final store = env['AJI_RUNTIME_STORE']?.trim() ?? '';
    if (store.isNotEmpty) return store;
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final bundled = Directory(p.join(exeDir, 'models'));
    if (bundled.existsSync()) return bundled.path;
    final local = env['LOCALAPPDATA']?.trim() ?? '';
    if (local.isNotEmpty) {
      return p.join(local, 'the-database', 'aji', 'packs');
    }
    return p.join(exeDir, 'models');
  }

  List<String> _listModels() {
    final cached = _modelPaths;
    if (cached != null) return cached;
    final result = <String>[];
    final dir = Directory(_resolveModelsDir());
    if (!dir.existsSync()) {
      _modelPaths = result;
      return result;
    }
    try {
      for (final entity in dir.listSync(recursive: true, followLinks: false)) {
        if (entity is File && entity.path.toLowerCase().endsWith('.onnx')) {
          result.add(entity.path);
        }
      }
    } catch (_) {}
    result.sort();
    _modelPaths = result;
    return result;
  }

  String? _pickModel(List<String> models, bool gray, int height) {
    String? find(String substr, [String scale = '2x_']) {
      for (final m in models) {
        final base = p.basename(m);
        if (base.startsWith(scale) && base.contains(substr)) return m;
      }
      return null;
    }

    if (gray) {
      var bucket = '2048p';
      for (final (limit, name) in _heightBuckets) {
        if (height <= limit) {
          bucket = name;
          break;
        }
      }
      return find('MangaJaNai_$bucket') ??
          find('MangaJaNai_1200p') ??
          find('MangaJaNai');
    }
    return find('IllustrationJaNai_V3denoise_SPAN_S') ??
        find('SPAN_S') ??
        find('IllustrationJaNai_V3denoise_FDAT_M') ??
        find('IllustrationJaNai_V3denoise') ??
        find('IllustrationJaNai');
  }

  _LoadedModel _loadModel(String path) {
    final cached = _models[path];
    if (cached != null) return cached;
    final pathBytes = utf8.encode(path);
    final pathPtr = _malloc(pathBytes.length + 1).cast<ffi.Uint8>();
    final paramsPtr = _malloc(
      ffi.sizeOf<_AjiModelParams>(),
    ).cast<_AjiModelParams>();
    final infoPtr = _malloc(ffi.sizeOf<_AjiModelInfo>()).cast<_AjiModelInfo>();
    ffi.Pointer<ffi.Void> handle = ffi.nullptr;
    try {
      pathPtr.asTypedList(pathBytes.length + 1)
        ..setAll(0, pathBytes)
        ..[pathBytes.length] = 0;
      final upperName = p.basename(path).toUpperCase();
      final slot =
          (upperName.contains('ILLUSTRATION') ||
              upperName.contains('FDAT') ||
              upperName.contains('_DAT'))
          ? 'color'
          : 'gray';
      final oldPath = _slotPaths[slot];
      if (oldPath != null && oldPath != path) {
        final oldModel = _models.remove(oldPath);
        _slotPaths.remove(slot);
        if (oldModel != null) {
          final holder = _malloc(ffi.sizeOf<ffi.Uint64>()).cast<ffi.Uint64>();
          try {
            holder.value = oldModel.handle.address;
            _release(holder.cast<ffi.Void>());
          } finally {
            _free(holder.cast<ffi.Void>());
          }
        }
      }
      final use1024 = _backend == _ajiImgDirectMl &&
          !upperName.contains('FDAT') &&
          !upperName.contains('_DAT');
      final tile = use1024 ? 1024 : 512;
      paramsPtr.ref
        ..onnxPath = pathPtr
        ..tileW = tile
        ..tileH = tile
        ..overlap = 64
        ..flags = 0;
      handle = _load(_ctx, paramsPtr);
      if (handle == ffi.nullptr) {
        throw StateError('模型加载失败: ${_lastErrorText()}');
      }
      final rc = _modelInfoGet(handle, infoPtr);
      if (rc != 0) {
        throw StateError('读取模型信息失败: ${_lastErrorText()}');
      }
      final info = _ModelInfo(
        infoPtr.ref.scale,
        infoPtr.ref.inChannels,
        infoPtr.ref.outChannels,
      );
      final loaded = _LoadedModel(handle, info);
      _models[path] = loaded;
      _slotPaths[slot] = path;
      return loaded;
    } catch (_) {
      if (handle != ffi.nullptr) {
        // best-effort release
      }
      rethrow;
    } finally {
      _free(pathPtr.cast());
      _free(paramsPtr.cast());
      _free(infoPtr.cast());
    }
  }

  bool _looksGray(Uint8List rgba, int width, int height) {
    final count = width * height;
    final step = math.max(1, count ~/ 200000);
    for (var i = 0; i < count; i += step) {
      final o = i * 4;
      final r = rgba[o];
      final g = rgba[o + 1];
      final b = rgba[o + 2];
      if ((r - g).abs() > _grayThreshold || (g - b).abs() > _grayThreshold) {
        return false;
      }
    }
    return true;
  }

  UpscalePixels? upscaleRgba(
    Uint8List rgba,
    int width,
    int height, {
    int? cancelToken,
  }) {
    final gray = _looksGray(rgba, width, height);
    final modelPath = _pickModel(_listModels(), gray, height);
    if (modelPath == null) {
      throw StateError('没有找到可用的 .onnx 模型');
    }
    final model = _loadModel(modelPath);
    final scale = model.info.scale;
    final outW = width * scale;
    final outH = height * scale;
    final channels = gray ? 1 : 3;
    final inLen = width * height * channels;
    final outLen = outW * outH * channels;

    final inPtr = _malloc(inLen).cast<ffi.Uint8>();
    final outPtr = _malloc(outLen).cast<ffi.Uint8>();
    final inStruct = _malloc(ffi.sizeOf<_AjiImgBuffer>()).cast<_AjiImgBuffer>();
    final outStruct = _malloc(
      ffi.sizeOf<_AjiImgBuffer>(),
    ).cast<_AjiImgBuffer>();
    try {
      final inList = inPtr.asTypedList(inLen);
      final pixels = width * height;
      if (gray) {
        for (var i = 0; i < pixels; i++) {
          final o = i * 4;
          final r = rgba[o];
          final g = rgba[o + 1];
          final b = rgba[o + 2];
          inList[i] = (r * 77 + g * 150 + b * 29) >> 8;
        }
      } else {
        var o = 0;
        for (var i = 0; i < pixels; i++) {
          final src = i * 4;
          inList[o++] = rgba[src];
          inList[o++] = rgba[src + 1];
          inList[o++] = rgba[src + 2];
        }
      }

      inStruct.ref
        ..width = width
        ..height = height
        ..channels = channels
        ..stride = width * channels
        ..data = inPtr;
      outStruct.ref
        ..width = outW
        ..height = outH
        ..channels = channels
        ..stride = outW * channels
        ..data = outPtr;

      ffi.NativeCallable<_UpscaleProgressNative>? progress;
      if (cancelToken != null && cancelToken > 0) {
        final flagPath = upscaleCancelFlagPath(cancelToken);
        progress = ffi.NativeCallable<_UpscaleProgressNative>.isolateLocal((
          ffi.Pointer<ffi.Void> _,
          int _,
          int _,
        ) {
          try {
            return File(flagPath).existsSync() ? 1 : 0;
          } catch (_) {
            return 0;
          }
        }, exceptionalReturn: 0);
      }
      final int rc;
      try {
        rc = _upscale(
          model.handle,
          inStruct,
          outStruct,
          progress?.nativeFunction ?? ffi.nullptr,
          ffi.nullptr,
        );
      } finally {
        progress?.close();
      }
      if (rc == _ajiImgCancelled) return null;
      if (rc != 0) {
        throw StateError('超分失败 (rc=$rc): ${_lastErrorText()}');
      }
      final outBytes = Uint8List.fromList(outPtr.asTypedList(outLen));
      return UpscalePixels(
        bytes: outBytes,
        width: outW,
        height: outH,
        gray: gray,
      );
    } finally {
      _free(inPtr.cast());
      _free(outPtr.cast());
      _free(inStruct.cast());
      _free(outStruct.cast());
    }
  }
}
