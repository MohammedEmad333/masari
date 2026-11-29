import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodle_reminder/services/course_zip_bundle.dart';
import 'package:moodle_reminder/services/local_course_library.dart';

void main() {
  late Directory sandbox;
  late LocalCourseLibrary library;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('course-zip-test-');
    library = LocalCourseLibrary(sandbox);
  });

  tearDown(() async {
    if (await sandbox.exists()) await sandbox.delete(recursive: true);
  });

  test('imports chapters, links and files into app-owned storage', () async {
    final manifest = jsonEncode({
      'v': 1,
      'name': 'Physics',
      'chapters': [
        {
          'name': 'Motion',
          'resources': [
            {'title': 'Lecture.pdf', 'file': 'files/1'},
            {'title': 'Video', 'url': 'https://example.edu/video'},
          ],
        },
      ],
    });
    final archive = Archive()
      ..addFile(
        ArchiveFile(
          'course.json',
          utf8.encode(manifest).length,
          utf8.encode(manifest),
        ),
      )
      ..addFile(ArchiveFile('files/1', 4, utf8.encode('test')));
    final zip = File('${sandbox.path}/course.zip');
    await zip.writeAsBytes(ZipEncoder().encode(archive));
    final preview = await CourseZipBundle.previewCourse(zip);
    expect(preview.name, 'Physics');
    expect(preview.chapters, 1);
    expect(preview.files, 1);
    expect(preview.links, 1);
    expect(await library.load(), isEmpty);
    final result = await CourseZipBundle.importCourse(zip, library);
    expect(result.name, 'Physics');
    expect(result.chapters.single.materials, hasLength(2));
    final file = result.chapters.single.materials.first;
    expect(file.isLink, isFalse);
    expect(await File(file.value).readAsString(), 'test');
    expect(
      result.chapters.single.materials.last.value,
      'https://example.edu/video',
    );
  });

  test('rejects missing ZIP attachment without modifying courses', () async {
    final manifest = utf8.encode(
      jsonEncode({
        'v': 1,
        'name': 'Missing attachment',
        'chapters': [
          {
            'name': 'Chapter',
            'resources': [
              {'title': 'Missing.pdf', 'file': 'files/1'},
            ],
          },
        ],
      }),
    );
    final archive = Archive()
      ..addFile(ArchiveFile('course.json', manifest.length, manifest));
    final zip = File('${sandbox.path}/missing-attachment.zip');
    await zip.writeAsBytes(ZipEncoder().encode(archive));

    await expectLater(
      CourseZipBundle.previewCourse(zip),
      throwsFormatException,
    );
    await expectLater(
      CourseZipBundle.importCourse(zip, library),
      throwsFormatException,
    );
    expect(await library.load(), isEmpty);
  });

  test('rejects invalid ZIP paths before touching storage', () async {
    final archive = Archive()
      ..addFile(ArchiveFile('../outside', 3, utf8.encode('bad')));
    final zip = File('${sandbox.path}/bad.zip');
    await zip.writeAsBytes(ZipEncoder().encode(archive));
    expect(() => CourseZipBundle.previewCourse(zip), throwsFormatException);
    expect(
      () => CourseZipBundle.importCourse(zip, library),
      throwsFormatException,
    );
  });


  test(
    'rejects oversized declared expansion before ZIP decompression',
    () async {
      final manifest = utf8.encode(
        jsonEncode({'v': 1, 'name': 'Bounded archive', 'chapters': <Object>[]}),
      );
      final archive = Archive()
        ..addFile(ArchiveFile('course.json', manifest.length, manifest));
      final encoded = Uint8List.fromList(ZipEncoder().encode(archive));
      final view = ByteData.sublistView(encoded);
      var centralDirectory = -1;
      for (var offset = 0; offset <= encoded.length - 46; offset++) {
        if (view.getUint32(offset, Endian.little) == 0x02014b50) {
          centralDirectory = offset;
          break;
        }
      }
      expect(centralDirectory, greaterThanOrEqualTo(0));
      view.setUint32(
        centralDirectory + 24,
        CourseZipBundle.maxExpandedBytes + 1,
        Endian.little,
      );
      final zip = File('${sandbox.path}/oversized-declaration.zip');
      await zip.writeAsBytes(encoded);
      await expectLater(
        CourseZipBundle.previewCourse(zip),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('expands beyond safety limit'),
          ),
        ),
      );
      await expectLater(
        CourseZipBundle.importCourse(zip, library),
        throwsA(isA<FormatException>()),
      );
      expect(await library.load(), isEmpty);
    },
  );;
}
