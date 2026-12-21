import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/notion/markdown_to_notion_blocks.dart';
import 'package:fluxseek/services/notion/notion_config.dart';

void main() {
  test('converts headings, rich text, lists, todos, quote, divider, image, and table', () {
    const md = '''
# Heading One

## Heading Two

#### Heading Four

Paragraph with **bold**, *italic*, ~~strike~~, `inline`, and [Link](https://example.com).

- Bullet A
- Bullet B

1. First
2. Second

- [ ] Todo open
- [x] Todo done

> Quoted text

---

![Diagram](https://example.com/pic.png)

| Col A | Col B |
| --- | --- |
| 1 | 2 |
''';

    final blocks = markdownToNotionBlocks(md);
    final types = blocks.map((b) => b['type']).toList();

    expect(types, contains('heading_1'));
    expect(types, contains('heading_2'));
    expect(types, contains('heading_3')); // h4 downgraded to heading_3
    expect(types, contains('paragraph'));
    expect(types, contains('bulleted_list_item'));
    expect(types, contains('numbered_list_item'));
    expect(types, contains('to_do'));
    expect(types, contains('quote'));
    expect(types, contains('divider'));
    expect(types, contains('image'));
    expect(types, contains('table'));

    final todoBlocks = blocks.where((b) => b['type'] == 'to_do').toList();
    expect(todoBlocks.length, 2);
    expect((todoBlocks[0]['to_do'] as Map)['checked'], isFalse);
    expect((todoBlocks[1]['to_do'] as Map)['checked'], isTrue);

    final table = blocks.firstWhere((b) => b['type'] == 'table')['table'] as Map;
    expect(table['table_width'], 2);
    expect((table['children'] as List).length, 2);
  });

  test('normalizes code languages and chunks long code > 2000 chars', () {
    final longCode = 'x' * 4500;
    final blocks = markdownToNotionBlocks('```py\n$longCode\n```');
    expect(blocks.length, 1);
    final code = blocks.single['code'] as Map;
    expect(code['language'], 'python');
    final richText = code['rich_text'] as List;
    expect(richText.length, 3);
    for (final span in richText) {
      final content = ((span as Map)['text'] as Map)['content'] as String;
      expect(content.length, lessThanOrEqualTo(kNotionMaxTextChunk));
    }
    expect(normalizeNotionCodeLanguage('unknown-lang'), 'plain text');
  });

  test('converts HTML post content to Markdown and Notion blocks', () {
    const html = '<h2>Title</h2><p>Hello <strong>World</strong></p><pre><code class="language-js">console.log(1);</code></pre>';
    final md = htmlToMarkdown(html);
    expect(md, contains('## Title'));
    expect(md, contains('**World**'));
    expect(md, contains('```js'));

    final blocks = htmlToNotionBlocks(html);
    expect(blocks.map((b) => b['type']).toList(), [
      'heading_2',
      'paragraph',
      'code',
    ]);
  });

  test('chunks Notion blocks into batches of at most 100', () {
    final blocks = List.generate(
      235,
      (i) => {
        'object': 'block',
        'type': 'paragraph',
        'paragraph': {
          'rich_text': [
            {
              'type': 'text',
              'text': {'content': 'Block $i'},
            },
          ],
        },
      },
    );
    final chunks = chunkNotionBlocks(blocks);
    expect(chunks.map((c) => c.length).toList(), [100, 100, 35]);
  });

  test('normalizes Notion database IDs from raw hex or URL', () {
    expect(
      NotionConfig.normalizeDatabaseId('0123456789abcdef0123456789abcdef'),
      '01234567-89ab-cdef-0123-456789abcdef',
    );
    expect(
      NotionConfig.normalizeDatabaseId(
        'https://www.notion.so/team/My-DB-0123456789abcdef0123456789abcdef?v=123',
      ),
      '01234567-89ab-cdef-0123-456789abcdef',
    );
  });
}
