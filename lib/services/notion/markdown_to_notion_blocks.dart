import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:markdown/markdown.dart' as md;

/// Maximum UTF-16 code units allowed per Notion `rich_text` content chunk.
const int kNotionMaxTextChunk = 2000;

/// Maximum number of child blocks accepted per Notion create/append request.
const int kNotionMaxBlocksPerBatch = 100;

const Set<String> _supportedNotionLanguages = {
  'abap',
  'arduino',
  'bash',
  'basic',
  'c',
  'clojure',
  'coffeescript',
  'c++',
  'c#',
  'css',
  'dart',
  'diff',
  'docker',
  'elixir',
  'elm',
  'erlang',
  'flow',
  'fortran',
  'f#',
  'gherkin',
  'glsl',
  'go',
  'graphql',
  'groovy',
  'haskell',
  'html',
  'java',
  'javascript',
  'json',
  'julia',
  'kotlin',
  'latex',
  'less',
  'lisp',
  'livescript',
  'lua',
  'makefile',
  'markdown',
  'markup',
  'matlab',
  'mermaid',
  'nix',
  'objective-c',
  'ocaml',
  'pascal',
  'perl',
  'php',
  'plain text',
  'powershell',
  'prolog',
  'protobuf',
  'python',
  'r',
  'reason',
  'ruby',
  'rust',
  'sass',
  'scala',
  'scheme',
  'scss',
  'shell',
  'sql',
  'swift',
  'typescript',
  'vb.net',
  'verilog',
  'vhdl',
  'visual basic',
  'webassembly',
  'xml',
  'yaml',
};

const Map<String, String> _languageAliases = {
  'sh': 'shell',
  'zsh': 'bash',
  'js': 'javascript',
  'mjs': 'javascript',
  'ts': 'typescript',
  'py': 'python',
  'rb': 'ruby',
  'rs': 'rust',
  'yml': 'yaml',
  'cpp': 'c++',
  'cc': 'c++',
  'cxx': 'c++',
  'cs': 'c#',
  'csharp': 'c#',
  'kt': 'kotlin',
  'md': 'markdown',
  'txt': 'plain text',
  'text': 'plain text',
  'dockerfile': 'docker',
  'objectivec': 'objective-c',
  'objc': 'objective-c',
};

/// Normalizes a fenced code block language tag into a Notion-supported value.
String normalizeNotionCodeLanguage(String? raw) {
  final cleaned = (raw ?? '').trim().toLowerCase();
  if (cleaned.isEmpty) return 'plain text';
  final mapped = _languageAliases[cleaned] ?? cleaned;
  if (_supportedNotionLanguages.contains(mapped)) return mapped;
  return 'plain text';
}

/// Splits a Notion block list into API-safe batches (max 100 blocks/request).
List<List<Map<String, dynamic>>> chunkNotionBlocks(
  List<Map<String, dynamic>> blocks, {
  int chunkSize = kNotionMaxBlocksPerBatch,
}) {
  if (blocks.isEmpty) return const [];
  final safeSize = chunkSize.clamp(1, kNotionMaxBlocksPerBatch);
  final chunks = <List<Map<String, dynamic>>>[];
  for (var i = 0; i < blocks.length; i += safeSize) {
    final end = (i + safeSize).clamp(0, blocks.length);
    chunks.add(blocks.sublist(i, end));
  }
  return chunks;
}

/// Converts NodeSeek post HTML into clean GitHub-flavored Markdown.
String htmlToMarkdown(String html) {
  if (html.trim().isEmpty) return '';
  final fragment = html_parser.parseFragment(html);
  final out = StringBuffer();
  _writeHtmlNodes(fragment.nodes, out, listDepth: 0);
  return out
      .toString()
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}

void _writeHtmlNodes(
  List<dom.Node> nodes,
  StringBuffer out, {
  required int listDepth,
}) {
  for (final node in nodes) {
    if (node is dom.Text) {
      out.write(node.text);
      continue;
    }
    if (node is! dom.Element) continue;
    final tag = node.localName?.toLowerCase() ?? '';
    switch (tag) {
      case 'h1':
      case 'h2':
      case 'h3':
      case 'h4':
      case 'h5':
      case 'h6':
        final level = int.parse(tag.substring(1));
        out.write('\n\n${'#' * level} ');
        _writeHtmlNodes(node.nodes, out, listDepth: listDepth);
        out.write('\n\n');
      case 'p':
        out.write('\n\n');
        _writeHtmlNodes(node.nodes, out, listDepth: listDepth);
        out.write('\n\n');
      case 'br':
        out.write('\n');
      case 'hr':
        out.write('\n\n---\n\n');
      case 'strong':
      case 'b':
        out.write('**');
        _writeHtmlNodes(node.nodes, out, listDepth: listDepth);
        out.write('**');
      case 'em':
      case 'i':
        out.write('*');
        _writeHtmlNodes(node.nodes, out, listDepth: listDepth);
        out.write('*');
      case 'del':
      case 's':
        out.write('~~');
        _writeHtmlNodes(node.nodes, out, listDepth: listDepth);
        out.write('~~');
      case 'code':
        final parentTag = node.parent?.localName?.toLowerCase();
        if (parentTag == 'pre') {
          out.write(node.text);
        } else {
          out.write('`${node.text}`');
        }
      case 'pre':
        final codeEl = node.querySelector('code');
        final langClass = codeEl?.classes.firstWhere(
          (c) => c.startsWith('language-'),
          orElse: () => '',
        );
        final lang =
            (langClass != null && langClass.length > 'language-'.length)
            ? langClass.substring('language-'.length)
            : '';
        final codeText = (codeEl ?? node).text.replaceAll(RegExp(r'\n+$'), '');
        out.write('\n\n```$lang\n$codeText\n```\n\n');
      case 'a':
        final href = node.attributes['href']?.trim() ?? '';
        final inner = StringBuffer();
        _writeHtmlNodes(node.nodes, inner, listDepth: listDepth);
        final label = inner.toString().trim();
        if (href.isNotEmpty && _isValidHttpUrl(href)) {
          out.write('[${label.isEmpty ? href : label}]($href)');
        } else {
          out.write(label);
        }
      case 'img':
        final src = node.attributes['src']?.trim() ?? '';
        final alt = node.attributes['alt']?.trim() ?? '';
        if (_isValidHttpUrl(src)) {
          out.write('\n\n![$alt]($src)\n\n');
        }
      case 'blockquote':
        final inner = StringBuffer();
        _writeHtmlNodes(node.nodes, inner, listDepth: listDepth);
        final lines = inner.toString().trim().split('\n');
        out.write('\n\n${lines.map((l) => '> $l').join('\n')}\n\n');
      case 'ul':
        out.write('\n');
        for (final child in node.children.where(
          (c) => c.localName?.toLowerCase() == 'li',
        )) {
          final inner = StringBuffer();
          _writeHtmlNodes(child.nodes, inner, listDepth: listDepth + 1);
          out.write('- ${inner.toString().trim()}\n');
        }
        out.write('\n');
      case 'ol':
        out.write('\n');
        var idx = 1;
        for (final child in node.children.where(
          (c) => c.localName?.toLowerCase() == 'li',
        )) {
          final inner = StringBuffer();
          _writeHtmlNodes(child.nodes, inner, listDepth: listDepth + 1);
          out.write('${idx++}. ${inner.toString().trim()}\n');
        }
        out.write('\n');
      case 'table':
        final rows = node.querySelectorAll('tr');
        if (rows.isNotEmpty) {
          out.write('\n\n');
          for (var i = 0; i < rows.length; i++) {
            final cells = rows[i]
                .querySelectorAll('th, td')
                .map((c) => c.text.replaceAll('\n', ' ').trim())
                .toList();
            if (cells.isEmpty) continue;
            out.write('| ${cells.join(' | ')} |\n');
            if (i == 0) {
              out.write('| ${List.filled(cells.length, '---').join(' | ')} |\n');
            }
          }
          out.write('\n');
        }
      default:
        _writeHtmlNodes(node.nodes, out, listDepth: listDepth);
    }
  }
}

/// Converts Markdown into Notion API block objects.
List<Map<String, dynamic>> markdownToNotionBlocks(String markdown) {
  if (markdown.trim().isEmpty) return const [];
  final document = md.Document(
    extensionSet: md.ExtensionSet.gitHubWeb,
    encodeHtml: false,
  );
  final nodes = document.parseLines(markdown.replaceAll('\r\n', '\n').split('\n'));
  final blocks = <Map<String, dynamic>>[];
  for (final node in nodes) {
    blocks.addAll(_convertTopLevelNode(node));
  }
  return blocks;
}

/// Convenience helper converting HTML directly into Notion API block objects.
List<Map<String, dynamic>> htmlToNotionBlocks(String html) {
  return markdownToNotionBlocks(htmlToMarkdown(html));
}

List<Map<String, dynamic>> _convertTopLevelNode(md.Node node) {
  if (node is md.Text) {
    final text = node.text.trim();
    if (text.isEmpty) return const [];
    return [_paragraphBlock(_splitTextChunks(text))];
  }
  if (node is! md.Element) return const [];

  switch (node.tag) {
    case 'h1':
      return [_headingBlock(1, _extractInlineRichText(node.children))];
    case 'h2':
      return [_headingBlock(2, _extractInlineRichText(node.children))];
    case 'h3':
    case 'h4':
    case 'h5':
    case 'h6':
      return [_headingBlock(3, _extractInlineRichText(node.children))];
    case 'hr':
      return [
        {'object': 'block', 'type': 'divider', 'divider': <String, dynamic>{}},
      ];
    case 'pre':
      return [_codeBlockFromPre(node)];
    case 'blockquote':
      return _quoteBlocks(node);
    case 'ul':
      return _listBlocks(node, ordered: false);
    case 'ol':
      return _listBlocks(node, ordered: true);
    case 'table':
      final tableBlock = _tableBlock(node);
      return tableBlock == null ? const [] : [tableBlock];
    case 'p':
      return _paragraphOrImageBlocks(node);
    default:
      final rich = _extractInlineRichText(node.children);
      if (rich.isEmpty) return const [];
      return [_paragraphBlock(rich)];
  }
}

List<Map<String, dynamic>> _paragraphOrImageBlocks(md.Element p) {
  final children = p.children ?? const <md.Node>[];
  final blocks = <Map<String, dynamic>>[];
  final pendingInline = <md.Node>[];

  void flushInline() {
    if (pendingInline.isEmpty) return;
    final rich = _extractInlineRichText(pendingInline);
    pendingInline.clear();
    if (_hasVisibleText(rich)) {
      blocks.add(_paragraphBlock(rich));
    }
  }

  for (final child in children) {
    if (child is md.Element && child.tag == 'img') {
      flushInline();
      final src = child.attributes['src']?.trim() ?? '';
      if (_isValidHttpUrl(src)) {
        final alt = child.attributes['alt']?.trim() ?? '';
        blocks.add({
          'object': 'block',
          'type': 'image',
          'image': {
            'type': 'external',
            'external': {'url': src},
            if (alt.isNotEmpty) 'caption': _splitTextChunks(alt),
          },
        });
      }
    } else {
      pendingInline.add(child);
    }
  }
  flushInline();
  return blocks;
}

Map<String, dynamic> _headingBlock(
  int level,
  List<Map<String, dynamic>> richText,
) {
  final type = 'heading_${level.clamp(1, 3)}';
  return {
    'object': 'block',
    'type': type,
    type: {'rich_text': _truncateRichTextList(richText)},
  };
}

Map<String, dynamic> _paragraphBlock(List<Map<String, dynamic>> richText) {
  return {
    'object': 'block',
    'type': 'paragraph',
    'paragraph': {'rich_text': _truncateRichTextList(richText)},
  };
}

Map<String, dynamic> _codeBlockFromPre(md.Element pre) {
  md.Element? codeEl;
  final children = pre.children ?? const <md.Node>[];
  for (final child in children) {
    if (child is md.Element && child.tag == 'code') {
      codeEl = child;
      break;
    }
  }
  String? rawLang;
  final classAttr = codeEl?.attributes['class'] ?? '';
  for (final cls in classAttr.split(RegExp(r'\s+'))) {
    if (cls.startsWith('language-')) {
      rawLang = cls.substring('language-'.length);
      break;
    }
  }
  final text = (codeEl?.textContent ?? pre.textContent).replaceAll(
    RegExp(r'\n+$'),
    '',
  );
  return {
    'object': 'block',
    'type': 'code',
    'code': {
      'language': normalizeNotionCodeLanguage(rawLang),
      'rich_text': _splitTextChunks(text),
    },
  };
}

List<Map<String, dynamic>> _quoteBlocks(md.Element quote) {
  final rich = _extractInlineRichText(quote.children);
  if (!_hasVisibleText(rich)) return const [];
  return [
    {
      'object': 'block',
      'type': 'quote',
      'quote': {'rich_text': _truncateRichTextList(rich)},
    },
  ];
}

List<Map<String, dynamic>> _listBlocks(
  md.Element list, {
  required bool ordered,
}) {
  final blocks = <Map<String, dynamic>>[];
  final children = list.children ?? const <md.Node>[];
  for (final child in children) {
    if (child is! md.Element || child.tag != 'li') continue;
    final liChildren = child.children ?? const <md.Node>[];

    // Detect GitHub task-list checkboxes (`<input type="checkbox">` or `[x] `).
    bool? todoChecked;
    final contentNodes = <md.Node>[];
    for (final node in liChildren) {
      if (node is md.Element && node.tag == 'input') {
        final type = node.attributes['type']?.toLowerCase();
        if (type == 'checkbox') {
          todoChecked = node.attributes.containsKey('checked');
          continue;
        }
      }
      contentNodes.add(node);
    }

    final rich = _extractInlineRichText(contentNodes);
    if (todoChecked == null && rich.isNotEmpty) {
      final first = rich.first;
      final firstContent = (first['text'] as Map?)?['content'] as String? ?? '';
      final match = RegExp(r'^\[([ xX])\]\s+').firstMatch(firstContent);
      if (match != null) {
        todoChecked = match.group(1)!.toLowerCase() == 'x';
        final stripped = firstContent.substring(match.end);
        rich[0] = _textSpan(
          stripped,
          annotations: first['annotations'] as Map<String, dynamic>?,
          href: (first['text'] as Map?)?['link']?['url'] as String?,
        );
      }
    }

    if (todoChecked != null) {
      blocks.add({
        'object': 'block',
        'type': 'to_do',
        'to_do': {
          'checked': todoChecked,
          'rich_text': _truncateRichTextList(rich),
        },
      });
    } else {
      final type = ordered ? 'numbered_list_item' : 'bulleted_list_item';
      blocks.add({
        'object': 'block',
        'type': type,
        type: {'rich_text': _truncateRichTextList(rich)},
      });
    }
  }
  return blocks;
}

Map<String, dynamic>? _tableBlock(md.Element table) {
  final allRows = <List<List<Map<String, dynamic>>>>[];
  var maxCols = 0;

  void collectSection(md.Element section) {
    for (final row in section.children ?? const <md.Node>[]) {
      if (row is! md.Element || row.tag != 'tr') continue;
      final cells = <List<Map<String, dynamic>>>[];
      for (final cell in row.children ?? const <md.Node>[]) {
        if (cell is! md.Element || (cell.tag != 'th' && cell.tag != 'td')) {
          continue;
        }
        cells.add(_extractInlineRichText(cell.children));
      }
      if (cells.isNotEmpty) {
        if (cells.length > maxCols) maxCols = cells.length;
        allRows.add(cells);
      }
    }
  }

  for (final child in table.children ?? const <md.Node>[]) {
    if (child is! md.Element) continue;
    if (child.tag == 'thead' || child.tag == 'tbody') {
      collectSection(child);
    } else if (child.tag == 'tr') {
      collectSection(table);
      break;
    }
  }

  if (allRows.isEmpty || maxCols == 0) return null;

  final tableRows = allRows.map((row) {
    final padded = List<List<Map<String, dynamic>>>.from(row);
    while (padded.length < maxCols) {
      padded.add([_textSpan('')]);
    }
    return {
      'object': 'block',
      'type': 'table_row',
      'table_row': {'cells': padded},
    };
  }).toList();

  return {
    'object': 'block',
    'type': 'table',
    'table': {
      'table_width': maxCols,
      'has_column_header': true,
      'has_row_header': false,
      'children': tableRows,
    },
  };
}

List<Map<String, dynamic>> _extractInlineRichText(
  List<md.Node>? nodes, {
  bool bold = false,
  bool italic = false,
  bool strikethrough = false,
  bool code = false,
  String? href,
}) {
  if (nodes == null || nodes.isEmpty) return const [];
  final spans = <Map<String, dynamic>>[];

  void walk(
    List<md.Node> list, {
    required bool b,
    required bool i,
    required bool s,
    required bool c,
    required String? link,
  }) {
    for (final node in list) {
      if (node is md.Text) {
        final text = node.text;
        if (text.isEmpty) continue;
        final annotations = _buildAnnotations(
          bold: b,
          italic: i,
          strikethrough: s,
          code: c,
        );
        for (final chunk in _chunkString(text, kNotionMaxTextChunk)) {
          spans.add(
            _textSpan(
              chunk,
              annotations: annotations,
              href: _isValidHttpUrl(link) ? link : null,
            ),
          );
        }
      } else if (node is md.Element) {
        final children = node.children ?? const <md.Node>[];
        switch (node.tag) {
          case 'strong':
          case 'b':
            walk(children, b: true, i: i, s: s, c: c, link: link);
          case 'em':
          case 'i':
            walk(children, b: b, i: true, s: s, c: c, link: link);
          case 'del':
          case 's':
            walk(children, b: b, i: i, s: true, c: c, link: link);
          case 'code':
            walk(children, b: b, i: i, s: s, c: true, link: link);
          case 'a':
            final url = node.attributes['href']?.trim();
            walk(
              children,
              b: b,
              i: i,
              s: s,
              c: c,
              link: _isValidHttpUrl(url) ? url : link,
            );
          case 'br':
            spans.add(_textSpan('\n'));
          default:
            walk(children, b: b, i: i, s: s, c: c, link: link);
        }
      }
    }
  }

  walk(nodes, b: bold, i: italic, s: strikethrough, c: code, link: href);
  return spans;
}

Map<String, dynamic> _textSpan(
  String content, {
  Map<String, dynamic>? annotations,
  String? href,
}) {
  return {
    'type': 'text',
    'text': {
      'content': content,
      if (href != null && href.isNotEmpty) 'link': {'url': href},
    },
    if (annotations != null && annotations.isNotEmpty)
      'annotations': annotations,
  };
}

Map<String, dynamic>? _buildAnnotations({
  bool bold = false,
  bool italic = false,
  bool strikethrough = false,
  bool code = false,
}) {
  if (!bold && !italic && !strikethrough && !code) return null;
  return {
    if (bold) 'bold': true,
    if (italic) 'italic': true,
    if (strikethrough) 'strikethrough': true,
    if (code) 'code': true,
  };
}

List<Map<String, dynamic>> _splitTextChunks(String text) {
  if (text.isEmpty) return [_textSpan('')];
  return _chunkString(text, kNotionMaxTextChunk).map(_textSpan).toList();
}

List<Map<String, dynamic>> _truncateRichTextList(
  List<Map<String, dynamic>> list,
) {
  if (list.isEmpty) return [_textSpan('')];
  return list.length <= kNotionMaxBlocksPerBatch
      ? list
      : list.sublist(0, kNotionMaxBlocksPerBatch);
}

List<String> _chunkString(String value, int maxLen) {
  if (value.length <= maxLen) return [value];
  final chunks = <String>[];
  var offset = 0;
  while (offset < value.length) {
    final end = (offset + maxLen).clamp(0, value.length);
    chunks.add(value.substring(offset, end));
    offset = end;
  }
  return chunks;
}

bool _hasVisibleText(List<Map<String, dynamic>> richText) {
  for (final item in richText) {
    final text = (item['text'] as Map?)?['content'] as String? ?? '';
    if (text.trim().isNotEmpty) return true;
  }
  return false;
}

bool _isValidHttpUrl(String? raw) {
  if (raw == null || raw.isEmpty) return false;
  final uri = Uri.tryParse(raw);
  if (uri == null) return false;
  return (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty;
}
