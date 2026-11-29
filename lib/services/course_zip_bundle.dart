import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:path_provider/path_provider.dart';

import 'local_course_library.dart';

/// Course ZIP: manifest plus explicitly indexed copied files. Never extract
/// arbitrary archive paths into the device filesystem.
class CourseZipBundle {
  const CourseZipBundle._();

  static const maxArchiveBytes = 40 * 1024 * 1024;
  static const maxExpandedBytes = 100 * 1024 * 1024;
  static const maxFiles = 300;
  static const maxChapters = 100;

  // Inspect the central directory before the archive package inflates data.
  // Reject ZIP64/multi-disk/encrypted entries and oversized expansion first.
  static Future<Archive> _decodeBounded(File zip) async {
    final bytes = await zip.readAsBytes();
    if (bytes.length > maxArchiveBytes) {
      throw const FormatException('ZIP exceeds size limit');
    }
    final data = ByteData.sublistView(bytes);
    final minimum = bytes.length > 65557 ? bytes.length - 65557 : 0;
    var end = -1;
    for (var offset = bytes.length - 22; offset >= minimum; offset--) {
      if (data.getUint32(offset, Endian.little) == 0x06054b50) {
        final commentLength = data.getUint16(offset + 20, Endian.little);
        if (offset + 22 + commentLength == bytes.length) {
          end = offset;
          break;
        }
      }
    }
    if (end < 0) throw const FormatException('Invalid ZIP directory');
    final disk = data.getUint16(end + 4, Endian.little);
    final directoryDisk = data.getUint16(end + 6, Endian.little);
    final diskEntries = data.getUint16(end + 8, Endian.little);
    final totalEntries = data.getUint16(end + 10, Endian.little);
    final directorySize = data.getUint32(end + 12, Endian.little);
    final directoryOffset = data.getUint32(end + 16, Endian.little);
    if (disk != 0 ||
        directoryDisk != 0 ||
        diskEntries != totalEntries ||
        totalEntries > maxFiles + 1 ||
        directorySize == 0xffffffff ||
        directoryOffset == 0xffffffff ||
        directoryOffset + directorySize > end) {
      throw const FormatException('Unsupported or unsafe ZIP directory');
    }
    var cursor = directoryOffset;
    var expanded = 0;
    for (var index = 0; index < totalEntries; index++) {
      if (cursor + 46 > directoryOffset + directorySize ||
          data.getUint32(cursor, Endian.little) != 0x02014b50) {
        throw const FormatException('Invalid ZIP entry directory');
      }
      final flags = data.getUint16(cursor + 8, Endian.little);
      final method = data.getUint16(cursor + 10, Endian.little);
      final compressed = data.getUint32(cursor + 20, Endian.little);
      final uncompressed = data.getUint32(cursor + 24, Endian.little);
      final nameLength = data.getUint16(cursor + 28, Endian.little);
      final extraLength = data.getUint16(cursor + 30, Endian.little);
      final commentLength = data.getUint16(cursor + 32, Endian.little);
      final startDisk = data.getUint16(cursor + 34, Endian.little);
      final recordLength = 46 + nameLength + extraLength + commentLength;
      if (nameLength == 0 ||
          cursor + recordLength > directoryOffset + directorySize ||
          (flags & 0x0001) != 0 ||
          (method != 0 && method != 8) ||
          compressed == 0xffffffff ||
          uncompressed == 0xffffffff ||
          startDisk != 0) {
        throw const FormatException('Unsupported or unsafe ZIP entry');
      }
      expanded += uncompressed;
      if (expanded > maxExpandedBytes) {
        throw const FormatException('ZIP expands beyond safety limit');
      }
      cursor += recordLength;
    }
    if (cursor != directoryOffset + directorySize) {
      throw const FormatException('Invalid ZIP directory length');
    }
    final archive = ZipDecoder().decodeBytes(bytes);
    if (archive.files.length != totalEntries) {
      throw const FormatException('ZIP entry count mismatch');
    }
    var actualExpanded = 0;
    for (final entry in archive.files) {
      actualExpanded += entry.size;
      if (actualExpanded > maxExpandedBytes) {
        throw const FormatException('ZIP expands beyond safety limit');
      }
    }
    return archive;
  }

  static Future<File> exportCourse(LocalCourse course) async {
    final cache = await getTemporaryDirectory();
    final output = File(
      '${cache.path}/moodle-course-${DateTime.now().microsecondsSinceEpoch}.zip',
    );
    final encoder = ZipFileEncoder();
    encoder.create(output.path);
    try {
      final chapters = <Map<String, Object>>[];
      var serial = 0;
      for (final chapter in course.chapters) {
        final resources = <Map<String, Object>>[];
        for (final item in chapter.materials) {
          if (item.isLink) {
            resources.add({'title': item.title, 'url': item.value});
          } else {
            final original = File(item.value);
            if (!await original.exists()) continue;
            if (++serial > maxFiles) {
              throw const FormatException('Too many attached files');
            }
            final path = 'files/$serial';
            await encoder.addFile(original, path);
            resources.add({'title': item.title, 'file': path});
          }
        }
        chapters.add({'name': chapter.name, 'resources': resources});
      }
      final manifest = File(
        '${cache.path}/course-${DateTime.now().microsecondsSinceEpoch}.json',
      );
      await manifest.writeAsString(
        jsonEncode({'v': 1, 'name': course.name, 'chapters': chapters}),
      );
      try {
        await encoder.addFile(manifest, 'course.json');
      } finally {
        await manifest.delete();
      }
    } finally {
      encoder.close();
    }
    if (await output.length() > maxArchiveBytes) {
      await output.delete();
      throw const FormatException('ZIP exceeds sharing size limit');
    }
    return output;
  }

  /// Reads ZIP summary without copying attachments into app storage.
  static Future<({String name, int chapters, int files, int links})>
  previewCourse(File zip) async {
    if (await zip.length() > maxArchiveBytes) {
      throw const FormatException('ZIP exceeds size limit');
    }
    final archive = await _decodeBounded(zip);
    if (archive.files.length > maxFiles + 1) {
      throw const FormatException('Too many ZIP entries');
    }
    final entries = <String, ArchiveFile>{};
    var expandedSize = 0;
    for (final entry in archive.files) {
      final fileMatch = RegExp(r'^files/[0-9]+').firstMatch(entry.name);
      final validFile = fileMatch != null && fileMatch.group(0) == entry.name;
      if (!entry.isFile ||
          (entry.name != 'course.json' && !validFile) ||
          entries.containsKey(entry.name)) {
        throw const FormatException('Unsafe ZIP entry');
      }
      expandedSize += entry.size;
      if (expandedSize > maxExpandedBytes) {
        throw const FormatException('ZIP expands beyond safety limit');
      }
      entries[entry.name] = entry;
    }
    final manifest = entries['course.json'];
    if (manifest == null || manifest.size > 1024 * 1024) {
      throw const FormatException('Invalid ZIP manifest');
    }
    final decoded = jsonDecode(utf8.decode(manifest.readBytes() ?? <int>[]));
    if (decoded is! Map ||
        decoded['v'] != 1 ||
        decoded['name'] is! String ||
        (decoded['name'] as String).trim().isEmpty ||
        decoded['chapters'] is! List) {
      throw const FormatException('Invalid course metadata');
    }
    final chapters = decoded['chapters'] as List;
    if (chapters.length > maxChapters) {
      throw const FormatException('Too many chapters');
    }
    var files = 0;
    var links = 0;
    for (final chapter in chapters) {
      if (chapter is! Map ||
          chapter['name'] is! String ||
          chapter['resources'] is! List) {
        throw const FormatException('Invalid chapter');
      }
      for (final resource in chapter['resources'] as List) {
        if (resource is! Map || resource['title'] is! String) {
          throw const FormatException('Invalid material');
        }
        if (resource['file'] is String &&
            entries.containsKey(resource['file'])) {
          files++;
        } else if (resource['url'] is String) {
          links++;
        } else {
          throw const FormatException('Invalid material reference');
        }
      }
    }
    return (
      name: decoded['name'] as String,
      chapters: chapters.length,
      files: files,
      links: links,
    );
  }

  static Future<LocalCourse> importCourse(
    File zip,
    LocalCourseLibrary library,
  ) async {
    if (await zip.length() > maxArchiveBytes) {
      throw const FormatException('ZIP exceeds size limit');
    }
    final archive = await _decodeBounded(zip);
    if (archive.files.length > maxFiles + 1) {
      throw const FormatException('Too many ZIP entries');
    }
    var expandedSize = 0;
    final entries = <String, ArchiveFile>{};
    for (final entry in archive.files) {
      if (!entry.isFile) {
        throw const FormatException('Unsupported ZIP entry');
      }
      if (entry.name != 'course.json' &&
          !RegExp(r'^files/[0-9]+$').hasMatch(entry.name)) {
        throw const FormatException('Unsafe ZIP entry');
      }
      if (entries.containsKey(entry.name)) {
        throw const FormatException('Duplicate ZIP path');
      }
      expandedSize += entry.size;
      if (expandedSize > maxExpandedBytes) {
        throw const FormatException('ZIP expands beyond safety limit');
      }
      entries[entry.name] = entry;
    }
    final manifest = entries['course.json'];
    if (manifest == null || manifest.size > 1024 * 1024) {
      throw const FormatException('Invalid ZIP manifest');
    }
    final data = jsonDecode(utf8.decode(manifest.readBytes() ?? <int>[]));
    if (data is! Map ||
        data['v'] != 1 ||
        data['name'] is! String ||
        data['chapters'] is! List ||
        (data['name'] as String).trim().isEmpty) {
      throw const FormatException('Invalid course metadata');
    }
    final chapterData = data['chapters'] as List;
    if (chapterData.length > maxChapters) {
      throw const FormatException('Too many chapters');
    }
    final chapters = <CourseChapter>[];
    final created = <CourseMaterial>[];
    try {
      for (final chapter in chapterData) {
        if (chapter is! Map ||
            chapter['name'] is! String ||
            chapter['resources'] is! List) {
          throw const FormatException('Invalid chapter');
        }
        final resources = <CourseMaterial>[];
        for (final item in chapter['resources'] as List) {
          if (item is! Map || item['title'] is! String) {
            throw const FormatException('Invalid material');
          }
          final title = item['title'] as String;
          if (title.trim().isEmpty || title.length > 250) {
            throw const FormatException('Invalid material title');
          }
          if (item['url'] is String) {
            resources.add(library.createLink(title, item['url'] as String));
          } else if (item['file'] is String) {
            final path = item['file'] as String;
            final entry = entries[path];
            if (!RegExp(r'^files/[0-9]+$').hasMatch(path) || entry == null) {
              throw const FormatException('Missing or invalid attachment');
            }
            final folder = await Directory.systemTemp.createTemp('course-zip-');
            try {
              final source = File('${folder.path}/attachment');
              await source.writeAsBytes(entry.readBytes() ?? <int>[]);
              final attached = await library.importFile(source.path, title);
              created.add(attached);
              resources.add(attached);
            } finally {
              await folder.delete(recursive: true);
            }
          } else {
            throw const FormatException('Unsupported material');
          }
        }
        chapters.add(
          CourseChapter(
            id: library.newId(),
            name: chapter['name'] as String,
            materials: resources,
          ),
        );
      }
      return LocalCourse(
        id: library.newId(),
        name: data['name'] as String,
        chapters: chapters,
      );
    } catch (_) {
      for (final item in created) {
        await library.deleteMaterial(item);
      }
      rethrow;
    }
  }
}
