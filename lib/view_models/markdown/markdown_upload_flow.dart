part of 'markdown_document_viewmodel.dart';

/// 文档附件上传流程：占位插入、进度回调与取消；拆出以控制 ViewModel 文件规模。
extension MarkdownUploadFlow on MarkdownDocumentViewModel {
  void _insertUploadPlaceholder(String token) {
    final value = controller.value;
    final offset = value.selection.isValid
        ? value.selection.start
        : value.text.length;
    final leading = _blockBreakBefore(value.text, offset);
    final marker = _uploadMarker(token);
    _uploadLeadingBreaks[token] = leading;
    final insertion = '$leading$marker\n\n';
    final newText = value.text.replaceRange(offset, offset, insertion);
    controller.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: offset + insertion.length),
    );
    if (mode.value == MarkdownEditorMode.edit) {
      richEditor.replaceDocument(newText);
    }
  }

  String _blockBreakBefore(String text, int offset) {
    if (offset == 0) return '';
    if (offset >= 2 && text.substring(offset - 2, offset) == '\n\n') {
      return '';
    }
    if (text[offset - 1] == '\n') return '\n';
    return '\n\n';
  }

  String _uploadMarker(String token) => '![附件上传中…](sw-upload:$token)';

  void _replaceUploadPlaceholder(String token, String? markdown) {
    final marker = _uploadMarker(token);
    final value = controller.value;
    final markerIndex = value.text.indexOf(marker);
    if (markerIndex < 0) return;
    final leading = markdown == null ? (_uploadLeadingBreaks[token] ?? '') : '';
    final canRemoveLeading =
        leading.isNotEmpty &&
        markerIndex >= leading.length &&
        value.text.substring(markerIndex - leading.length, markerIndex) ==
            leading;
    final index = canRemoveLeading ? markerIndex - leading.length : markerIndex;
    var end = markerIndex + marker.length;
    if (markdown == null) {
      // 只移除本占位插入的段落换行；用户新增的其他正文保持不变。
      var trailing = 0;
      while (trailing < 2 &&
          end + trailing < value.text.length &&
          value.text[end + trailing] == '\n') {
        trailing++;
      }
      end += trailing;
    }
    final replacement = markdown ?? '';
    final selection = value.selection;
    final nextText = value.text.replaceRange(index, end, replacement);
    controller.value = TextEditingValue(
      text: nextText,
      selection: _selectionAfterReplace(
        selection,
        index,
        end,
        replacement.length,
      ),
    );
    if (mode.value == MarkdownEditorMode.edit) {
      richEditor.replaceDocument(nextText, preserveSelection: true);
    }
  }

  TextSelection _selectionAfterReplace(
    TextSelection selection,
    int start,
    int end,
    int replacementLength,
  ) {
    if (!selection.isValid) return selection;
    int shift(int offset) {
      if (offset < start) return offset;
      if (offset <= end) return start + replacementLength;
      return offset + replacementLength - (end - start);
    }

    return selection.copyWith(
      baseOffset: shift(selection.baseOffset),
      extentOffset: shift(selection.extentOffset),
    );
  }

  Future<bool> uploadImageBytes(
    List<int> bytes,
    String fileName, {
    String? ref,
  }) => _runUpload(
    fileName: fileName,
    upload: (documentId, onProgress, cancelToken) => _service.uploadImage(
      documentId: documentId,
      bytes: bytes,
      fileName: fileName,
      onProgress: onProgress,
      cancelToken: cancelToken,
    ),
  );

  Future<bool> uploadAttachmentFile({
    required String filePath,
    required String fileName,
  }) => _runUpload(
    fileName: fileName,
    upload: (documentId, onProgress, cancelToken) =>
        _service.uploadAttachmentFile(
          documentId: documentId,
          filePath: filePath,
          fileName: fileName,
          onProgress: onProgress,
          cancelToken: cancelToken,
        ),
  );

  /// 取消当前上传；服务层在下一分块边界抛出取消错误并中止节点会话。
  void cancelUpload() {
    final token = _uploadCancelToken;
    if (!uploadingImage.value || uploadCancelling.value || token == null) {
      return;
    }
    uploadCancelling.value = true;
    token.cancel();
  }

  Future<bool> _runUpload({
    required String fileName,
    required Future<MarkdownImageUpload> Function(
      String documentId,
      void Function(int sent, int total)? onProgress,
      MarkdownTransferCancelToken cancelToken,
    )
    upload,
  }) async {
    final current = document.value;
    if (current == null ||
        uploadingImage.value ||
        _nodeChanging ||
        nodeChanged.value ||
        _disposed) {
      return false;
    }
    _lastUploadCancelled = false;
    final token = '${++_uploadSequence}-${current.id}';
    _uploadTokens.add(token);
    _insertUploadPlaceholder(token);
    uploadingImage.value = true;
    uploadingImageName.value = fileName;
    uploadProgress.value = 0;
    uploadCancelling.value = false;
    final cancelToken = MarkdownTransferCancelToken();
    _uploadCancelToken = cancelToken;
    final generation = _editGeneration;
    try {
      final uploaded = await upload(current.id, (sent, total) {
        if (_disposed || generation != _editGeneration) return;
        uploadProgress.value = total > 0
            ? (sent / total).clamp(0.0, 1.0).toDouble()
            : 0;
      }, cancelToken);
      if (_disposed || generation != _editGeneration) return false;
      _replaceUploadPlaceholder(token, uploaded.markdown);
      return true;
    } catch (error) {
      final cancelled =
          cancelToken.isCancelled ||
          (error is MarkdownException &&
              error.code == 'markdown_transfer_cancelled');
      if (cancelled) _lastUploadCancelled = true;
      if (!_disposed && generation == _editGeneration) {
        _replaceUploadPlaceholder(token, null);
        if (!cancelled) saveError.value = _message(error);
      }
      return false;
    } finally {
      _uploadTokens.remove(token);
      _uploadLeadingBreaks.remove(token);
      if (!_disposed) {
        // 即使节点已切换，也要结束旧请求留下的全局上传状态。
        uploadingImage.value = false;
        uploadingImageName.value = '';
        uploadProgress.value = 0;
        uploadCancelling.value = false;
        if (identical(_uploadCancelToken, cancelToken)) {
          _uploadCancelToken = null;
        }
        if (generation == _editGeneration && _uploadTokens.isEmpty && isDirty) {
          scheduleSave();
        }
      }
    }
  }
}
