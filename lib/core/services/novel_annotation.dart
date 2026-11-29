import 'dart:convert';

import 'package:flutter/painting.dart';

enum NovelAnnotationKind {
  bookmark('bookmark', '书签'),
  highlight('highlight', '划线'),
  thought('thought', '想法');

  const NovelAnnotationKind(this.wireName, this.label);

  final String wireName;
  final String label;

  static NovelAnnotationKind fromWire(String value) {
    return NovelAnnotationKind.values.firstWhere(
      (kind) => kind.wireName == value,
      orElse: () => NovelAnnotationKind.highlight,
    );
  }
}

class ReaderAnnotationColors {
  static const List<Color> palette = <Color>[
    Color(0xFFFFE08A),
    Color(0xFFB7E4C7),
    Color(0xFFBBD7FF),
    Color(0xFFD9C2FF),
    Color(0xFFFFC2C2),
  ];

  static const List<String> names = <String>['黄色', '绿色', '蓝色', '紫色', '红色'];

  const ReaderAnnotationColors._();
}

class ReaderAnnotationSelection {
  final int chapterIndex;
  final String chapterId;
  final int start;
  final int end;
  final String quote;

  const ReaderAnnotationSelection({
    required this.chapterIndex,
    required this.chapterId,
    required this.start,
    required this.end,
    required this.quote,
  });

  ReaderAnnotationSelection copyWith({int? start, int? end}) {
    return ReaderAnnotationSelection(
      chapterIndex: chapterIndex,
      chapterId: chapterId,
      start: start ?? this.start,
      end: end ?? this.end,
      quote: quote,
    );
  }

  ReaderAnnotationSelection? trimmed() {
    final text = quote;
    var leading = 0;
    while (leading < text.length && _isTrimBoundary(text.codeUnitAt(leading))) {
      leading++;
    }
    var trailing = text.length;
    while (trailing > leading &&
        _isTrimBoundary(text.codeUnitAt(trailing - 1))) {
      trailing--;
    }
    if (trailing <= leading) return null;
    return ReaderAnnotationSelection(
      chapterIndex: chapterIndex,
      chapterId: chapterId,
      start: start + leading,
      end: start + trailing,
      quote: text.substring(leading, trailing),
    );
  }

  static bool _isTrimBoundary(int codeUnit) {
    return codeUnit == 0x20 ||
        codeUnit == 0x09 ||
        codeUnit == 0x0a ||
        codeUnit == 0x0d ||
        codeUnit == 0x3000;
  }
}

class NovelAnnotation {
  final String id;
  final String novelId;
  final String chapterId;
  final int chapterIndex;
  final int start;
  final int end;
  final String quote;
  final NovelAnnotationKind kind;
  final int color;
  final String? note;
  final DateTime createdAt;
  final DateTime updatedAt;

  const NovelAnnotation({
    required this.id,
    required this.novelId,
    required this.chapterId,
    required this.chapterIndex,
    required this.start,
    required this.end,
    required this.quote,
    required this.kind,
    required this.color,
    required this.note,
    required this.createdAt,
    required this.updatedAt,
  });

  factory NovelAnnotation.fromJson(Map<String, dynamic> json) {
    return NovelAnnotation(
      id: json['id']?.toString() ?? '',
      novelId: json['novel_id']?.toString() ?? '',
      chapterId: json['chapter_id']?.toString() ?? '',
      chapterIndex: (json['chapter_index'] as num?)?.toInt() ?? 0,
      start: (json['start'] as num?)?.toInt() ?? 0,
      end: (json['end'] as num?)?.toInt() ?? 0,
      quote: json['quote']?.toString() ?? '',
      kind: NovelAnnotationKind.fromWire(
        json['kind']?.toString() ?? 'highlight',
      ),
      color:
          (json['color'] as num?)?.toInt() ??
          ReaderAnnotationColors.palette.first.toARGB32(),
      note: json['note']?.toString(),
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      updatedAt:
          DateTime.tryParse(json['updated_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'novel_id': novelId,
      'chapter_id': chapterId,
      'chapter_index': chapterIndex,
      'start': start,
      'end': end,
      'quote': quote,
      'kind': kind.wireName,
      'color': color,
      'note': note,
      'created_at': createdAt.toUtc().toIso8601String(),
      'updated_at': updatedAt.toUtc().toIso8601String(),
    };
  }

  String toJsonString() => jsonEncode(toJson());

  NovelAnnotation copyWith({
    String? id,
    String? novelId,
    String? chapterId,
    int? chapterIndex,
    int? start,
    int? end,
    String? quote,
    NovelAnnotationKind? kind,
    int? color,
    String? note,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return NovelAnnotation(
      id: id ?? this.id,
      novelId: novelId ?? this.novelId,
      chapterId: chapterId ?? this.chapterId,
      chapterIndex: chapterIndex ?? this.chapterIndex,
      start: start ?? this.start,
      end: end ?? this.end,
      quote: quote ?? this.quote,
      kind: kind ?? this.kind,
      color: color ?? this.color,
      note: note ?? this.note,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
