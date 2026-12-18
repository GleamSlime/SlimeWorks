import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/services/markdown_library_service.dart';
import '../models/markdown_models.dart';

/// 下载附件并交给系统保存/分享；远程字节只写入临时文件，不整文件驻留内存。
class MarkdownAttachmentSaver {
  const MarkdownAttachmentSaver(this.service);

  final MarkdownLibraryService service;

  Future<String?> downloadAndSave({
    required String documentId,
    required String ref,
    required String fileName,
    void Function(int received, int total)? onProgress,
    MarkdownTransferCancelToken? cancelToken,
    void Function()? onDownloaded,
  }) async {
    if (!isSafeMarkdownDocumentId(documentId)) {
      throw ArgumentError.value(documentId, 'documentId', '文档 ID 必须是安全的路径段');
    }
    final safeName = preferredMarkdownAttachmentName(
      fileName: fileName,
      ref: ref,
    );
    final tempDir = await getTemporaryDirectory();
    final attachmentsRoot = p.join(tempDir.path, 'markdown_attachments');
    final directory = Directory(p.join(attachmentsRoot, documentId));
    if (!p.isWithin(attachmentsRoot, directory.path)) {
      throw ArgumentError.value(documentId, 'documentId', '文档 ID 越过了附件临时目录');
    }
    await directory.create(recursive: true);
    final staged = p.join(
      directory.path,
      '${DateTime.now().microsecondsSinceEpoch}_$safeName',
    );
    final file = await service.downloadAttachmentFile(
      documentId: documentId,
      ref: ref,
      destinationPath: staged,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    try {
      cancelToken?.throwIfCancelled();
    } catch (_) {
      if (await file.exists()) await file.delete();
      rethrow;
    }
    onDownloaded?.call();

    if (!kIsWeb &&
        (Platform.isMacOS || Platform.isWindows || Platform.isLinux)) {
      final destination = await FilePicker.platform.saveFile(
        dialogTitle: '保存附件',
        fileName: safeName,
        type: FileType.any,
      );
      if (destination == null) return null;
      await file.copy(destination);
      return destination;
    }

    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, name: safeName)],
        subject: safeName,
      ),
    );
    return file.path;
  }
}

@visibleForTesting
bool isSafeMarkdownDocumentId(String documentId) {
  if (documentId.isEmpty || documentId.length > 160) return false;
  if (p.isAbsolute(documentId) ||
      documentId == '.' ||
      documentId == '..' ||
      documentId.contains('..') ||
      documentId.contains('\x00')) {
    return false;
  }
  return RegExp(r'^[A-Za-z0-9_.-]+$').hasMatch(documentId);
}

String preferredMarkdownAttachmentName({
  required String fileName,
  required String ref,
}) {
  final requested = fileName.trim().isEmpty ? p.basename(ref) : fileName;
  var safeName = safeMarkdownAttachmentName(requested);
  if (p.extension(safeName).isEmpty) {
    final extension = p.extension(p.basename(ref));
    if (RegExp(r'^\.[A-Za-z0-9]{1,16}$').hasMatch(extension)) {
      safeName = '$safeName$extension';
    }
  }
  return safeName;
}

@visibleForTesting
String safeMarkdownAttachmentName(String input) {
  final base = p.basename(input.replaceAll('\\', '/')).trim();
  final cleaned = base
      .replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '_')
      .replaceAll(RegExp(r'[<>:"/\\|?*]'), '_');
  if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') return 'attachment';
  return cleaned.length > 180
      ? cleaned.substring(cleaned.length - 180)
      : cleaned;
}
