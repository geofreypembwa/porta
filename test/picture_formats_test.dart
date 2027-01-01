import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_router.dart';
import 'package:porta/features/gallery/domain/gallery_item.dart';
import 'package:porta/features/images/domain/image_item.dart';
import 'package:porta/features/images/formats/convert.dart';
import 'package:porta/features/images/viewer_image.dart';

const _folder = 'test/fixtures/pictures';

Uint8List _fixture(String name) => File('$_folder/$name').readAsBytesSync();

/// A picture as the engine decodes it: its size and RGBA pixels.
typedef _Seen = ({int width, int height, Uint8List rgba});

Future<_Seen> _decode(Uint8List encoded) async {
  final codec = await ui.instantiateImageCodec(encoded);
  final image = (await codec.getNextFrame()).image;
  final data = await image.toByteData(
    format: ui.ImageByteFormat.rawStraightRgba,
  );
  final seen = (
    width: image.width,
    height: image.height,
    rgba: data!.buffer.asUint8List(),
  );
  image.dispose();
  codec.dispose();
  return seen;
}

List<int> _at(_Seen picture, int x, int y) {
  final at = (y * picture.width + x) * 4;
  return picture.rgba.sublist(at, at + 4);
}

/// [found] is the same picture as [wanted], give or take [slack] a channel.
void _same(_Seen found, _Seen wanted, {int slack = 0, String? reason}) {
  expect(found.width, wanted.width, reason: reason);
  expect(found.height, wanted.height, reason: reason);
  var worst = 0;
  for (var i = 0; i < wanted.rgba.length; i++) {
    worst = math.max(worst, (found.rgba[i] - wanted.rgba[i]).abs());
  }
  expect(worst, lessThanOrEqualTo(slack), reason: reason);
}

/// Reads [name] as PORTA would: routed by its bytes, then converted.
Future<_Seen> _read(String name) async {
  final bytes = _fixture(name);
  final format = detectImageFormat(bytes, extension: name.split('.').last);
  expect(format, isNotNull, reason: '$name was not recognised');
  return _decode(convertNow(format!, bytes).bytes);
}

Matcher _trouble(PictureTrouble trouble) => throwsA(
  isA<PictureError>().having((error) => error.trouble, 'trouble', trouble),
);

void main() {
  late _Seen base;
  late _Seen quad;
  late _Seen mono;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    base = await _decode(_fixture('base.png'));
    quad = await _decode(_fixture('quad.png'));
    mono = await _decode(_fixture('mono.png'));
  });

  test('TIFF: every packing gives the same pixels', () async {
    for (final name in [
      'lzw.tif',
      'zip.tif',
      'packbits.tif',
      'deep.tif',
      'tiled.tif',
      'planar.tif',
    ]) {
      _same(await _read(name), base, reason: name);
    }
    _same(await _read('palette.tif'), quad, reason: 'palette');
    _same(await _read('cmyk.tif'), quad, reason: 'cmyk');
    _same(await _read('bilevel.tif'), mono, reason: 'black and white');
    // Fax packing goes to the image package.
    _same(await _read('fax.tif'), mono, reason: 'fax');
  });

  test('TIFF: transparency is kept and a turned scan is turned', () async {
    final seen = await _read('alpha.tif');
    expect(_at(seen, 2, 2)[0], 255);
    expect(_at(seen, 2, 2)[3], inInclusiveRange(126, 129));

    // Stored 20 by 16, to be shown turned a quarter clockwise.
    final turned = await _read('turned.tif');
    expect((turned.width, turned.height), (16, 20));
    // The top left of the file (red) ends up at the top right.
    expect(_at(turned, 14, 2), [255, 0, 0, 255]);
    expect(_at(turned, 1, 2), [0, 0, 255, 255]);
  });

  test('TGA, Netpbm, QOI and PCX give the same pixels', () async {
    for (final name in [
      'plain.tga',
      'rle.tga',
      'binary.ppm',
      'text.ppm',
      'full.qoi',
      'colour.pcx',
    ]) {
      _same(await _read(name), base, reason: name);
    }
    _same(await _read('palette.pcx'), quad, reason: 'palette.pcx');
    _same(await _read('bits.pbm'), mono, reason: 'bits.pbm');
  });

  test('Photoshop: the flattened picture, 8 and 16 bit', () async {
    _same(await _read('flat.psd'), base);
    _same(await _read('deep.psd'), base);
  });

  test('EXR is brought down from light to screen colours', () async {
    final seen = await _read('hdr.exr');
    expect((seen.width, seen.height), (quad.width, quad.height));
    final red = _at(seen, 2, 2);
    expect(red[0], greaterThan(200));
    expect(red[1], lessThan(60));
    expect(red[2], lessThan(60));
  });

  test('an icon opens at its largest size', () async {
    final bytes = _fixture('icon.ico');
    expect(detectImageFormat(bytes), ImageFormat.ico);
    final seen = await _decode(bytes);
    expect((seen.width, seen.height), (20, 16));
  });

  test('Krita and OpenRaster show their flattened picture', () async {
    Uint8List zipped(String inside) {
      final zip = Archive()
        ..addFile(
          ArchiveFile.string('mimetype', 'image/openraster')
            ..compression = CompressionType.none,
        )
        ..addFile(ArchiveFile(inside, quad.width, _fixture('quad.png')));
      return Uint8List.fromList(ZipEncoder().encode(zip));
    }

    final whole = zipped('mergedimage.png');
    expect(detectImageFormat(whole), ImageFormat.layered);
    final converted = convertNow(ImageFormat.layered, whole);
    expect(converted.note, isNull);
    _same(await _decode(converted.bytes), quad);

    final small = convertNow(ImageFormat.layered, zipped('preview.png'));
    expect(small.note, contains('small preview'));

    expect(
      () => convertNow(ImageFormat.layered, zipped('stack.xml')),
      _trouble(PictureTrouble.noPreview),
    );
  });

  test('an Apple icon gives its largest PNG', () async {
    List<int> entry(String type, List<int> data) => [
      ...type.codeUnits,
      ...(ByteData(4)..setUint32(0, data.length + 8)).buffer.asUint8List(),
      ...data,
    ];
    final entries = [
      ...entry('ic07', _fixture('quad.png')),
      ...entry('ic08', _fixture('base.png')),
    ];
    final bytes = Uint8List.fromList(entry('icns', entries));
    expect(detectImageFormat(bytes), ImageFormat.icns);
    _same(await _decode(convertNow(ImageFormat.icns, bytes).bytes), base);
  });

  group('camera RAW', () {
    /// A TIFF-like file holding [orientation], a small JPEG and a larger one.
    Uint8List camera(List<List<int>> pictures, {int orientation = 1}) {
      final head = ByteData(26)
        ..setUint16(0, 0x4949, Endian.little)
        ..setUint16(2, 42, Endian.little)
        ..setUint32(4, 8, Endian.little)
        ..setUint16(8, 1, Endian.little)
        ..setUint16(10, 274, Endian.little)
        ..setUint16(12, 3, Endian.little)
        ..setUint32(14, 1, Endian.little)
        ..setUint16(18, orientation, Endian.little);
      return Uint8List.fromList([
        ...head.buffer.asUint8List(),
        for (final picture in pictures) ...[...picture, 1, 2, 3],
        ...List.filled(64, 0xff),
      ]);
    }

    test('the largest JPEG inside is the preview', () {
      final small = _fixture('small.jpg');
      final large = _fixture('preview.jpg');
      final file = camera([small, large]);
      for (final name in ['dng', 'cr2', 'nef', 'arw']) {
        expect(
          detectImageFormat(file, extension: name),
          ImageFormat.raw,
          reason: name,
        );
      }
      expect(detectImageFormat(file, extension: 'tif'), ImageFormat.tiff);

      final converted = convertNow(ImageFormat.raw, file);
      expect(converted.note, contains('does not develop RAW'));
      expect(converted.bytes, large);
    });

    test('the camera’s turn is given to a preview that has none', () async {
      final file = camera([_fixture('preview.jpg')], orientation: 6);
      final seen = await _decode(convertNow(ImageFormat.raw, file).bytes);
      expect((seen.width, seen.height), (17, 23));
    });

    test('raw data kept as lossless JPEG is passed over', () {
      // Start of image, a lossless frame (SOF3), a scan and the end.
      final lossless = [
        0xff, 0xd8, 0xff, 0xc3, 0x00, 0x0b, 0x08, 0x10, 0x00, 0x10, 0x00, //
        0x01, 0x01, 0x11, 0x00, 0xff, 0xda, 0x00, 0x02, 0x00, 0xff, 0xd9,
      ];
      expect(
        () => convertNow(ImageFormat.raw, camera([lossless])),
        _trouble(PictureTrouble.noPreview),
      );
    });
  });

  group('SVG', () {
    const head =
        '<svg xmlns="http://www.w3.org/2000/svg" '
        'xmlns:xlink="http://www.w3.org/1999/xlink" width="20" height="10">';
    const red = '<rect width="10" height="10" fill="#ff0000"/>';

    Future<_Seen> drawn(String body, {int edge = 40}) async {
      final bytes = Uint8List.fromList('$head$body</svg>'.codeUnits);
      expect(detectImageFormat(bytes, extension: 'svg'), ImageFormat.svg);
      final converted = await convertPicture(
        ImageFormat.svg,
        bytes,
        edge: edge,
      );
      return _decode(converted.bytes);
    }

    test('is drawn at the asked size, with nothing behind it', () async {
      final seen = await drawn(red);
      expect((seen.width, seen.height), (40, 20));
      expect(_at(seen, 5, 5), [255, 0, 0, 255]);
      expect(_at(seen, 30, 5)[3], 0);
    });

    test('runs no script and follows no link out of the file', () async {
      final outside = File('$_folder/quad.png').absolute.uri;
      final seen = await drawn(
        '<script>throw new Error()</script>'
        '<image width="20" height="10" xlink:href="$outside"/>'
        '<image width="20" height="10" href="https://example.com/a.png"/>',
      );
      expect(seen.rgba.where((value) => value != 0), isEmpty);
    });

    test('refuses an embedded picture that is too large', () async {
      // A TIFF header is enough for the size to be read: 20000 by 20000.
      final png = Uint8List.fromList(_fixture('quad.png'));
      ByteData.sublistView(png)
        ..setUint32(16, 20000)
        ..setUint32(20, 20000);
      // The header's check sum covers the size.
      final crc = getCrc32(png.sublist(12, 29));
      ByteData.sublistView(png).setUint32(29, crc);
      await expectLater(
        drawn(
          '<image width="20" height="10" '
          'href="data:image/png;base64,${base64Encode(png)}"/>',
        ),
        _trouble(PictureTrouble.tooLarge),
      );
    });

    test('packed as .svgz, and broken', () async {
      final packed = Uint8List.fromList(
        gzip.encode('$head$red</svg>'.codeUnits),
      );
      expect(detectImageFormat(packed, extension: 'svgz'), ImageFormat.svg);
      final converted = await convertPicture(ImageFormat.svg, packed, edge: 40);
      expect(_at(await _decode(converted.bytes), 5, 5), [255, 0, 0, 255]);

      await expectLater(
        convertPicture(
          ImageFormat.svg,
          Uint8List.fromList('<svg><rect'.codeUnits),
        ),
        _trouble(PictureTrouble.damaged),
      );
    });

    test('a web page or a plain text file is not taken for one', () {
      Uint8List text(String value) => Uint8List.fromList(value.codeUnits);
      expect(
        detectImageFormat(text('<!DOCTYPE html><svg>'), extension: 'svg'),
        isNull,
      );
      expect(detectImageFormat(text('<svg></svg>'), extension: 'html'), isNull);
      expect(detectImageFormat(text('<svg></svg>')), ImageFormat.svg);
    });
  });

  test('a header asking for too much memory is refused', () {
    final tga = Uint8List.fromList(_fixture('plain.tga'));
    ByteData.sublistView(tga)
      ..setUint16(12, 30000, Endian.little)
      ..setUint16(14, 30000, Endian.little);
    expect(
      () => convertNow(ImageFormat.tga, tga),
      _trouble(PictureTrouble.tooLarge),
    );
    final ppm = Uint8List.fromList('P6 100000 100000 255\n'.codeUnits);
    expect(
      () => convertNow(ImageFormat.pnm, ppm),
      _trouble(PictureTrouble.tooLarge),
    );
  });

  test('broken files only ever end in a PictureError', () {
    final random = math.Random(7);
    for (final name in [
      'lzw.tif',
      'zip.tif',
      'packbits.tif',
      'tiled.tif',
      'palette.tif',
      'fax.tif',
      'rle.tga',
      'text.ppm',
      'bits.pbm',
      'full.qoi',
      'colour.pcx',
      'palette.pcx',
      'flat.psd',
      'hdr.exr',
    ]) {
      final whole = _fixture(name);
      final format = detectImageFormat(whole, extension: name.split('.').last)!;
      for (var round = 0; round < 60; round++) {
        var broken = Uint8List.fromList(whole);
        if (round.isEven) {
          broken = broken.sublist(0, random.nextInt(broken.length));
        } else {
          for (var i = 0; i < 4; i++) {
            broken[random.nextInt(broken.length)] = random.nextInt(256);
          }
        }
        try {
          convertNow(format, broken);
        } on PictureError {
          // What a broken file should give.
        }
      }
    }
  });

  test('Gallery shows a RAW and its photo once, unless the RAW was chosen', () {
    GalleryItem photo(String name, {String? folder = '/dcim'}) =>
        GalleryItem.photo(
          ImageItem(
            reference: Uri.file('${folder ?? '/picked'}/$name'),
            details: FileDetails(name: name),
            folder: folder,
          ),
        );
    final items = [
      photo('IMG_1.jpg'),
      photo('IMG_1.dng'),
      photo('PXL_2.RAW-01.COVER.jpg'),
      photo('PXL_2.RAW-02.ORIGINAL.dng'),
      photo('ALONE.cr2'),
      photo('IMG_1.dng', folder: '/elsewhere'),
      photo('IMG_1.dng', folder: null),
    ];
    List<String> shown(Set<Uri> keep) => [
      for (final item in withoutRawTwins(items, keep: keep))
        item.reference.path,
    ];

    expect(shown(const {}), [
      '/dcim/IMG_1.jpg',
      '/dcim/PXL_2.RAW-01.COVER.jpg',
      '/dcim/ALONE.cr2',
      '/elsewhere/IMG_1.dng',
      '/picked/IMG_1.dng',
    ]);
    expect(shown({Uri.file('/dcim/IMG_1.dng')}), contains('/dcim/IMG_1.dng'));
  });

  group('in the viewer', () {
    SelectedFile file(String name) => SelectedFile(
      details: FileDetails(name: name),
      access: LocalFileAccess('$_folder/$name'),
    );

    test('a converted picture is loaded with its size', () async {
      final image = await loadViewerImage(file('lzw.tif'), ImageFormat.tiff);
      expect((image.width, image.height), (23, 17));
      expect(image.animated, isFalse);
    });

    test('a moving PNG or WebP is marked, a still one is not', () async {
      for (final (name, format) in [
        ('moving.png', ImageFormat.png),
        ('moving.webp', ImageFormat.webp),
      ]) {
        expect(
          (await loadViewerImage(file(name), format)).animated,
          isTrue,
          reason: name,
        );
      }
      final still = await loadViewerImage(file('quad.png'), ImageFormat.png);
      expect(still.animated, isFalse);
    });

    test('a routed RAW or TGA is recognised by its name', () async {
      expect(await routeFile(file('plain.tga')), isA<ImageRoute>());
      for (final name in ['a.TIF', 'a.dng', 'a.psd', 'a.svgz', 'a.ico']) {
        expect(isImageName(name), isTrue, reason: name);
        expect(
          FileCategory.fromExtension(name.split('.').last.toLowerCase()),
          FileCategory.images,
          reason: name,
        );
      }
    });
  });
}
