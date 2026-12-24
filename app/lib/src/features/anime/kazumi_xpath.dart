// Clean-room MPL-2.0 HTML DOM & XPath 1.0 subset evaluator for Kazumi JSON rules.
//
// Zero GPL code copied; implemented from scratch to evaluate standard Kazumi rule
// selectors (`//tag`, `/tag`, `./tag`, `..`, `*`, `[@attr='val']`,
// `[contains(@attr,'val')]`, `[starts-with(@attr,'val')]`, `[1]`, `[last()]`,
// `|` union, `/@attr`, `/text()`, `string()`, `normalize-space()`).

/// Minimal DOM node produced by the clean-room HTML parser.
class KazumiHtmlNode {
  KazumiHtmlNode({
    required this.tag,
    this.text,
    Map<String, String>? attributes,
    this.parent,
  }) : attributes = attributes ?? <String, String>{};

  /// Lowercase element tag name, `#document` for root, or `#text` for text node.
  final String tag;
  final String? text;
  final Map<String, String> attributes;
  KazumiHtmlNode? parent;
  final List<KazumiHtmlNode> children = <KazumiHtmlNode>[];

  bool get isText => tag == '#text';
  bool get isDocument => tag == '#document';
  bool get isElement => !isText && !isDocument;

  List<KazumiHtmlNode> get elementChildren =>
      children.where((c) => c.isElement).toList(growable: false);

  String? attr(String name) => attributes[name.toLowerCase()];

  /// Concatenated text content of this node and all descendants.
  String get textContent {
    if (isText) return text ?? '';
    final buf = StringBuffer();
    void visit(KazumiHtmlNode node) {
      if (node.isText) {
        buf.write(node.text ?? '');
      } else {
        for (final child in node.children) {
          visit(child);
        }
      }
    }
    visit(this);
    return buf.toString();
  }

  /// Direct text children concatenated (for `text()`).
  String get directText {
    if (isText) return text ?? '';
    final buf = StringBuffer();
    for (final child in children) {
      if (child.isText) buf.write(child.text ?? '');
    }
    return buf.toString();
  }
}

const Set<String> _voidHtmlTags = <String>{
  'area', 'base', 'br', 'col', 'embed', 'hr', 'img', 'input',
  'link', 'meta', 'param', 'source', 'track', 'wbr',
};

const Set<String> _rawTextTags = <String>{'script', 'style', 'textarea'};

const Set<String> _pClosingBlockTags = <String>{
  'address', 'article', 'aside', 'blockquote', 'details', 'div', 'dl',
  'fieldset', 'figcaption', 'figure', 'footer', 'form', 'h1', 'h2', 'h3',
  'h4', 'h5', 'h6', 'header', 'hr', 'main', 'menu', 'nav', 'ol', 'p', 'pre',
  'section', 'table', 'ul',
};

/// HTML5 implied end-tag rules: `(open tags to auto-close, scope boundaries)`.
(Set<String>, Set<String>)? _impliedCloseRule(String opening) => switch (opening) {
  'li' => (const {'li'}, const {'ul', 'ol', 'menu', 'table'}),
  'dt' || 'dd' => (const {'dt', 'dd'}, const {'dl', 'table'}),
  'option' => (const {'option'}, const {'select', 'datalist', 'optgroup'}),
  'optgroup' => (const {'option', 'optgroup'}, const {'select', 'datalist'}),
  'tr' => (const {'tr', 'td', 'th'}, const {'table', 'thead', 'tbody', 'tfoot'}),
  'td' || 'th' => (const {'td', 'th'}, const {'tr', 'table'}),
  'thead' || 'tbody' || 'tfoot' => (const {'tr', 'td', 'th', 'thead', 'tbody', 'tfoot'}, const {'table'}),
  _ when _pClosingBlockTags.contains(opening) => (const {'p'}, const {'table', 'td', 'th', 'button', 'html'}),
  _ => null,
};

void _closeImpliedTags(List<KazumiHtmlNode> stack, String opening) {
  final rule = _impliedCloseRule(opening);
  if (rule == null) return;
  final (targets, boundaries) = rule;
  for (var k = stack.length - 1; k >= 1; k--) {
    final open = stack[k].tag;
    if (boundaries.contains(open)) return;
    if (targets.contains(open)) {
      stack.removeRange(k, stack.length);
      k = stack.length;
    }
  }
}

/// Decodes common HTML entities including decimal and hex character references.
String decodeHtmlEntities(String input) {
  if (!input.contains('&')) return input;
  return input.replaceAllMapped(RegExp(r'&(#x?[0-9a-fA-F]+|[a-zA-Z]+);'), (m) {
    final token = m.group(1)!;
    if (token.startsWith('#x') || token.startsWith('#X')) {
      final code = int.tryParse(token.substring(2), radix: 16);
      return code != null ? String.fromCharCode(code) : m.group(0)!;
    }
    if (token.startsWith('#')) {
      final code = int.tryParse(token.substring(1));
      return code != null ? String.fromCharCode(code) : m.group(0)!;
    }
    return switch (token) {
      'amp' => '&', 'lt' => '<', 'gt' => '>', 'quot' => '"', 'apos' => "'",
      'nbsp' => ' ', 'hellip' => '…', 'mdash' => '—', 'ndash' => '–',
      'middot' => '·', 'ldquo' => '“', 'rdquo' => '”', 'lsquo' => '‘',
      'rsquo' => '’', 'times' => '×', 'copy' => '©', _ => m.group(0)!,
    };
  });
}

/// Resilient clean-room HTML parser returning a `#document` root [KazumiHtmlNode].
KazumiHtmlNode parseKazumiHtml(String html) {
  final root = KazumiHtmlNode(tag: '#document');
  final stack = <KazumiHtmlNode>[root];
  final len = html.length;
  var i = 0;

  void appendText(String raw) {
    if (raw.isEmpty) return;
    final decoded = decodeHtmlEntities(raw);
    stack.last.children.add(
      KazumiHtmlNode(tag: '#text', text: decoded, parent: stack.last),
    );
  }

  while (i < len) {
    final lt = html.indexOf('<', i);
    if (lt < 0) {
      appendText(html.substring(i));
      break;
    }
    if (lt > i) {
      appendText(html.substring(i, lt));
    }

    // Comment <!-- ... -->
    if (html.startsWith('<!--', lt)) {
      final end = html.indexOf('-->', lt + 4);
      i = end < 0 ? len : end + 3;
      continue;
    }
    // DOCTYPE / declaration / PI
    if (lt + 1 < len && (html[lt + 1] == '!' || html[lt + 1] == '?')) {
      final end = html.indexOf('>', lt + 2);
      i = end < 0 ? len : end + 1;
      continue;
    }
    // Closing tag </tag>
    if (lt + 1 < len && html[lt + 1] == '/') {
      final end = html.indexOf('>', lt + 2);
      if (end < 0) break;
      final closeTag = html.substring(lt + 2, end).trim().toLowerCase();
      for (var k = stack.length - 1; k >= 1; k--) {
        if (stack[k].tag == closeTag) {
          stack.removeRange(k, stack.length);
          break;
        }
      }
      i = end + 1;
      continue;
    }

    // Opening tag
    final parsed = _parseOpenTag(html, lt);
    if (parsed == null) {
      appendText('<');
      i = lt + 1;
      continue;
    }
    final (tag, attrs, selfClosing, nextIdx) = parsed;
    _closeImpliedTags(stack, tag);
    final node = KazumiHtmlNode(
      tag: tag,
      attributes: attrs,
      parent: stack.last,
    );
    stack.last.children.add(node);
    i = nextIdx;

    if (!selfClosing && !_voidHtmlTags.contains(tag)) {
      if (_rawTextTags.contains(tag)) {
        final closeMatch = RegExp(
          '</$tag\\s*>',
          caseSensitive: false,
        ).firstMatch(html.substring(i));
        if (closeMatch == null) {
          node.children.add(
            KazumiHtmlNode(tag: '#text', text: html.substring(i), parent: node),
          );
          break;
        }
        final rawText = html.substring(i, i + closeMatch.start);
        if (rawText.isNotEmpty) {
          node.children.add(
            KazumiHtmlNode(tag: '#text', text: rawText, parent: node),
          );
        }
        i += closeMatch.end;
      } else {
        stack.add(node);
      }
    }
  }
  return root;
}

(String, Map<String, String>, bool, int)? _parseOpenTag(String html, int lt) {
  final len = html.length;
  var i = lt + 1;
  while (i < len && _isSpace(html.codeUnitAt(i))) {
    i++;
  }
  final nameStart = i;
  while (i < len && _isTagNameChar(html.codeUnitAt(i))) {
    i++;
  }
  if (i == nameStart) return null;
  final tag = html.substring(nameStart, i).toLowerCase();
  final attrs = <String, String>{};
  var selfClosing = false;

  while (i < len) {
    while (i < len && _isSpace(html.codeUnitAt(i))) {
      i++;
    }
    if (i >= len) break;
    if (html[i] == '>') return (tag, attrs, selfClosing, i + 1);
    if (html[i] == '/' && i + 1 < len && html[i + 1] == '>') {
      return (tag, attrs, true, i + 2);
    }

    final attrStart = i;
    while (i < len &&
        !_isSpace(html.codeUnitAt(i)) &&
        html[i] != '=' &&
        html[i] != '>' &&
        html[i] != '/') {
      i++;
    }
    if (i == attrStart) {
      i++;
      continue;
    }
    final attrName = html.substring(attrStart, i).toLowerCase();
    while (i < len && _isSpace(html.codeUnitAt(i))) {
      i++;
    }
    var attrVal = '';
    if (i < len && html[i] == '=') {
      i++;
      while (i < len && _isSpace(html.codeUnitAt(i))) {
        i++;
      }
      if (i < len && (html[i] == '"' || html[i] == "'")) {
        final quote = html[i++];
        final valStart = i;
        while (i < len && html[i] != quote) {
          i++;
        }
        attrVal = decodeHtmlEntities(html.substring(valStart, i));
        if (i < len && html[i] == quote) i++;
      } else {
        final valStart = i;
        while (i < len && !_isSpace(html.codeUnitAt(i)) && html[i] != '>') {
          i++;
        }
        attrVal = decodeHtmlEntities(html.substring(valStart, i));
      }
    }
    attrs[attrName] = attrVal;
  }
  return (tag, attrs, selfClosing, len);
}

bool _isSpace(int c) => c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D;
bool _isTagNameChar(int c) =>
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    (c >= 0x30 && c <= 0x39) ||
    c == 0x2D ||
    c == 0x5F ||
    c == 0x3A;

/// Evaluates an XPath expression returning matched element/text [KazumiHtmlNode]s.
List<KazumiHtmlNode> evaluateKazumiXPathNodes(
  KazumiHtmlNode contextNode,
  String rawXpath,
) {
  final expr = rawXpath.trim();
  if (expr.isEmpty) return const [];
  final branches = _splitTopLevel(expr, '|');
  final seen = <KazumiHtmlNode>{};
  final out = <KazumiHtmlNode>[];
  for (final branch in branches) {
    final matched = _evalBranchNodes(contextNode, branch.trim());
    for (final n in matched) {
      if (seen.add(n)) out.add(n);
    }
  }
  return out;
}

/// Evaluates an XPath expression returning extracted string values.
List<String> evaluateKazumiXPathStrings(
  KazumiHtmlNode contextNode,
  String rawXpath,
) {
  final expr = rawXpath.trim();
  if (expr.isEmpty) return const [];

  // Wrapper functions: normalize-space(...) or string(...)
  if (expr.startsWith('normalize-space(') && expr.endsWith(')')) {
    final inner = expr.substring(16, expr.length - 1).trim();
    final vals = inner.isEmpty
        ? [contextNode.textContent]
        : evaluateKazumiXPathStrings(contextNode, inner);
    return vals
        .map((s) => s.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
  }
  if (expr.startsWith('string(') && expr.endsWith(')')) {
    final inner = expr.substring(7, expr.length - 1).trim();
    final vals = inner.isEmpty
        ? [contextNode.textContent]
        : evaluateKazumiXPathStrings(contextNode, inner);
    return vals.isEmpty ? const [] : [vals.first];
  }

  final branches = _splitTopLevel(expr, '|');
  final out = <String>[];
  for (final branch in branches) {
    out.addAll(_evalBranchStrings(contextNode, branch.trim()));
  }
  return out;
}

List<String> _evalBranchStrings(KazumiHtmlNode contextNode, String branch) {
  if (branch.isEmpty) return const [];
  final steps = _parseSteps(branch);
  if (steps.isEmpty) return const [];
  final last = steps.last;

  // Attribute extractor: /@href or @href
  if (last.nodeTest.startsWith('@')) {
    final attrName = last.nodeTest.substring(1).toLowerCase();
    final prefixNodes = steps.length == 1
        ? [contextNode]
        : _runSteps(contextNode, steps.sublist(0, steps.length - 1));
    final vals = <String>[];
    for (final n in prefixNodes) {
      if (last.axis == _Axis.descendant) {
        for (final d in _descendantsAndSelf(n)) {
          final v = d.attr(attrName);
          if (v != null && v.isNotEmpty) vals.add(v);
        }
      } else {
        final v = n.attr(attrName);
        if (v != null && v.isNotEmpty) vals.add(v);
      }
    }
    return vals;
  }

  // Direct text() extractor
  if (last.nodeTest == 'text()') {
    final prefixNodes = steps.length == 1
        ? [contextNode]
        : _runSteps(contextNode, steps.sublist(0, steps.length - 1));
    final vals = <String>[];
    for (final n in prefixNodes) {
      final t = (last.axis == _Axis.descendant ? n.textContent : n.directText)
          .trim();
      if (t.isNotEmpty) vals.add(t);
    }
    return vals;
  }

  final nodes = _runSteps(contextNode, steps);
  return nodes
      .map((n) => n.textContent.replaceAll(RegExp(r'\s+'), ' ').trim())
      .where((s) => s.isNotEmpty)
      .toList(growable: false);
}

List<KazumiHtmlNode> _evalBranchNodes(KazumiHtmlNode contextNode, String branch) {
  if (branch.isEmpty) return const [];
  final steps = _parseSteps(branch);
  return _runSteps(contextNode, steps);
}

enum _Axis { child, descendant, self, parent }

class _XPathStep {
  const _XPathStep({
    required this.axis,
    required this.nodeTest,
    required this.predicates,
    required this.fromRoot,
  });

  final _Axis axis;
  final String nodeTest;
  final List<String> predicates;
  final bool fromRoot;
}

List<KazumiHtmlNode> _descendantsAndSelf(KazumiHtmlNode node) {
  final out = <KazumiHtmlNode>[];
  void walk(KazumiHtmlNode cur) {
    out.add(cur);
    for (final child in cur.children) {
      if (child.isElement) walk(child);
    }
  }
  walk(node);
  return out;
}

/// Runs location steps. Like Kazumi's `xpath_selector`, a leading `/` or `//`
/// evaluated on an element (e.g. a `searchList` card or `chapterRoads` route)
/// is relative to that element, never the whole document; if nothing matches,
/// the element itself is also allowed to satisfy the first `//` step.
List<KazumiHtmlNode> _runSteps(
  KazumiHtmlNode contextNode,
  List<_XPathStep> steps,
) {
  if (steps.isEmpty) return const [];
  final out = _runStepsFrom(contextNode, steps, includeSelf: false);
  if (out.isEmpty &&
      steps.first.fromRoot &&
      steps.first.axis == _Axis.descendant &&
      !contextNode.isDocument) {
    return _runStepsFrom(contextNode, steps, includeSelf: true);
  }
  return out;
}

List<KazumiHtmlNode> _runStepsFrom(
  KazumiHtmlNode contextNode,
  List<_XPathStep> steps, {
  required bool includeSelf,
}) {
  var current = <KazumiHtmlNode>[contextNode];
  var isFirst = true;

  for (final step in steps) {
    final next = <KazumiHtmlNode>[];
    final seen = <KazumiHtmlNode>{};
    final selfOk = includeSelf && isFirst;
    isFirst = false;
    for (final base in current) {
      final candidates = switch (step.axis) {
        _Axis.self => <KazumiHtmlNode>[base],
        _Axis.parent =>
          base.parent != null ? <KazumiHtmlNode>[base.parent!] : const <KazumiHtmlNode>[],
        _Axis.child => base.elementChildren,
        _Axis.descendant => _descendantsAndSelf(base)
            .where((n) => n.isElement && (selfOk || !identical(n, base)))
            .toList(growable: false),
      };
      final tagFiltered = _filterByNodeTest(candidates, step.nodeTest);
      // `//div[2]` means "2nd div child of its parent": positional predicates
      // on the descendant axis are evaluated per sibling group.
      final predFiltered =
          step.axis == _Axis.descendant && step.predicates.isNotEmpty
          ? _applyPredicatesPerParent(tagFiltered, step.predicates)
          : _applyPredicates(tagFiltered, step.predicates);
      for (final node in predFiltered) {
        if (seen.add(node)) next.add(node);
      }
    }
    current = next;
    if (current.isEmpty) break;
  }
  return current;
}

List<KazumiHtmlNode> _filterByNodeTest(
  List<KazumiHtmlNode> candidates,
  String test,
) {
  if (test == '*' || test == '.' || test == '..' || test == 'node()') {
    return candidates;
  }
  final lower = test.toLowerCase();
  return candidates.where((n) => n.tag == lower).toList(growable: false);
}

List<KazumiHtmlNode> _applyPredicatesPerParent(
  List<KazumiHtmlNode> nodes,
  List<String> predicates,
) {
  final groups = <KazumiHtmlNode?, List<KazumiHtmlNode>>{};
  for (final n in nodes) {
    (groups[n.parent] ??= <KazumiHtmlNode>[]).add(n);
  }
  final keep = <KazumiHtmlNode>{};
  for (final g in groups.values) {
    keep.addAll(_applyPredicates(g, predicates));
  }
  return nodes.where(keep.contains).toList(growable: false);
}

List<KazumiHtmlNode> _applyPredicates(
  List<KazumiHtmlNode> nodes,
  List<String> predicates,
) {
  var list = nodes;
  for (final pred in predicates) {
    if (list.isEmpty) break;
    final trimmed = pred.trim();
    final total = list.length;
    final matched = <KazumiHtmlNode>[];
    for (var idx = 0; idx < total; idx++) {
      if (_evalPredicate(list[idx], trimmed, idx + 1, total)) {
        matched.add(list[idx]);
      }
    }
    list = matched;
  }
  return list;
}

bool _evalPredicate(KazumiHtmlNode node, String pred, int pos1, int total) {
  // Logical OR / AND outside quotes and parentheses
  final orParts = _splitKeyword(pred, ' or ');
  if (orParts.length > 1) {
    return orParts.any((p) => _evalPredicate(node, p.trim(), pos1, total));
  }
  final andParts = _splitKeyword(pred, ' and ');
  if (andParts.length > 1) {
    return andParts.every((p) => _evalPredicate(node, p.trim(), pos1, total));
  }
  if (pred.startsWith('not(') && pred.endsWith(')')) {
    return !_evalPredicate(
      node,
      pred.substring(4, pred.length - 1).trim(),
      pos1,
      total,
    );
  }

  // Numeric index [1], [2], [last()], [last()-1]
  final asInt = int.tryParse(pred);
  if (asInt != null) return pos1 == asInt;
  if (pred == 'last()') return pos1 == total;
  final lastMinus = RegExp(r'^last\(\)\s*-\s*(\d+)$').firstMatch(pred);
  if (lastMinus != null) {
    return pos1 == total - int.parse(lastMinus.group(1)!);
  }
  final posCmp = RegExp(r'^position\(\)\s*([><=!]+)\s*(\d+)$').firstMatch(pred);
  if (posCmp != null) {
    final op = posCmp.group(1)!;
    final rhs = int.parse(posCmp.group(2)!);
    return switch (op) {
      '>' => pos1 > rhs,
      '>=' => pos1 >= rhs,
      '<' => pos1 < rhs,
      '<=' => pos1 <= rhs,
      '=' => pos1 == rhs,
      '!=' => pos1 != rhs,
      _ => false,
    };
  }

  // contains(lhs, 'rhs') / starts-with(lhs, 'rhs')
  final fnMatch = RegExp(
    r'^(contains|starts-with)\((.+?),\s*(.+)\)$',
  ).firstMatch(pred);
  if (fnMatch != null) {
    final fn = fnMatch.group(1)!;
    final lhs = _resolvePredicateValue(node, fnMatch.group(2)!.trim());
    final rhs = _unquote(fnMatch.group(3)!.trim());
    return fn == 'contains' ? lhs.contains(rhs) : lhs.startsWith(rhs);
  }

  // Equality / inequality: @attr='val' or @attr!="val" or text()='val'
  final eqMatch = RegExp(r'^(.+?)\s*(!=|=)\s*(.+)$').firstMatch(pred);
  if (eqMatch != null) {
    final lhs = _resolvePredicateValue(node, eqMatch.group(1)!.trim());
    final op = eqMatch.group(2)!;
    final rhs = _unquote(eqMatch.group(3)!.trim());
    return op == '=' ? lhs == rhs : lhs != rhs;
  }

  // Attribute existence: [@href]
  if (pred.startsWith('@')) {
    return node.attr(pred.substring(1)) != null;
  }

  // Child existence: [a] or [span]
  return evaluateKazumiXPathNodes(node, pred).isNotEmpty;
}

String _resolvePredicateValue(KazumiHtmlNode node, String expr) {
  if (expr.startsWith('@')) return node.attr(expr.substring(1)) ?? '';
  if (expr == '.' || expr == 'string(.)') return node.textContent;
  if (expr == 'text()') return node.directText;
  if (expr.startsWith("'") || expr.startsWith('"')) return _unquote(expr);
  final vals = evaluateKazumiXPathStrings(node, expr);
  return vals.isEmpty ? '' : vals.first;
}

String _unquote(String raw) {
  if (raw.length >= 2 &&
      ((raw.startsWith("'") && raw.endsWith("'")) ||
          (raw.startsWith('"') && raw.endsWith('"')))) {
    return raw.substring(1, raw.length - 1);
  }
  return raw;
}

List<_XPathStep> _parseSteps(String raw) {
  final steps = <_XPathStep>[];
  var i = 0;
  final len = raw.length;
  var firstStep = true;

  while (i < len) {
    var fromRoot = false;
    var axis = _Axis.child;

    if (raw.startsWith('//', i)) {
      fromRoot = firstStep;
      axis = _Axis.descendant;
      i += 2;
    } else if (raw[i] == '/') {
      fromRoot = firstStep;
      axis = _Axis.child;
      i += 1;
    } else if (raw.startsWith('.//', i)) {
      axis = _Axis.descendant;
      i += 3;
    } else if (raw.startsWith('./', i)) {
      axis = _Axis.child;
      i += 2;
    }

    if (i >= len) break;

    // Read token until `/` outside brackets/quotes
    final segStart = i;
    var bracketDepth = 0;
    var parenDepth = 0;
    String? quote;
    while (i < len) {
      final ch = raw[i];
      if (quote != null) {
        if (ch == quote) quote = null;
      } else if (ch == "'" || ch == '"') {
        quote = ch;
      } else if (ch == '[') {
        bracketDepth++;
      } else if (ch == ']') {
        if (bracketDepth > 0) bracketDepth--;
      } else if (ch == '(') {
        parenDepth++;
      } else if (ch == ')') {
        if (parenDepth > 0) parenDepth--;
      } else if (ch == '/' && bracketDepth == 0 && parenDepth == 0) {
        break;
      }
      i++;
    }

    final seg = raw.substring(segStart, i).trim();
    if (seg.isEmpty) continue;
    firstStep = false;

    if (seg == '.') {
      steps.add(
        _XPathStep(axis: _Axis.self, nodeTest: '.', predicates: const [], fromRoot: false),
      );
      continue;
    }
    if (seg == '..') {
      steps.add(
        _XPathStep(axis: _Axis.parent, nodeTest: '..', predicates: const [], fromRoot: false),
      );
      continue;
    }

    final (nodeTest, predicates) = _splitNodeTestAndPredicates(seg);
    steps.add(
      _XPathStep(
        axis: axis,
        nodeTest: nodeTest,
        predicates: predicates,
        fromRoot: fromRoot,
      ),
    );
  }
  return steps;
}

(String, List<String>) _splitNodeTestAndPredicates(String seg) {
  final firstBracket = seg.indexOf('[');
  if (firstBracket < 0) return (seg, const []);
  final nodeTest = seg.substring(0, firstBracket).trim();
  final preds = <String>[];
  var i = firstBracket;
  while (i < seg.length) {
    if (seg[i] != '[') {
      i++;
      continue;
    }
    var depth = 0;
    String? quote;
    final start = i + 1;
    while (i < seg.length) {
      final ch = seg[i];
      if (quote != null) {
        if (ch == quote) quote = null;
      } else if (ch == "'" || ch == '"') {
        quote = ch;
      } else if (ch == '[') {
        depth++;
      } else if (ch == ']') {
        depth--;
        if (depth == 0) {
          preds.add(seg.substring(start, i));
          i++;
          break;
        }
      }
      i++;
    }
  }
  return (nodeTest.isEmpty ? '*' : nodeTest, preds);
}

List<String> _splitTopLevel(String input, String sep) {
  final parts = <String>[];
  var bracket = 0;
  var paren = 0;
  String? quote;
  var start = 0;
  for (var i = 0; i < input.length; i++) {
    final ch = input[i];
    if (quote != null) {
      if (ch == quote) quote = null;
    } else if (ch == "'" || ch == '"') {
      quote = ch;
    } else if (ch == '[') {
      bracket++;
    } else if (ch == ']') {
      if (bracket > 0) bracket--;
    } else if (ch == '(') {
      paren++;
    } else if (ch == ')') {
      if (paren > 0) paren--;
    } else if (ch == sep && bracket == 0 && paren == 0) {
      parts.add(input.substring(start, i));
      start = i + 1;
    }
  }
  parts.add(input.substring(start));
  return parts;
}

List<String> _splitKeyword(String input, String keyword) {
  final parts = <String>[];
  var paren = 0;
  String? quote;
  var start = 0;
  for (var i = 0; i < input.length; i++) {
    final ch = input[i];
    if (quote != null) {
      if (ch == quote) quote = null;
    } else if (ch == "'" || ch == '"') {
      quote = ch;
    } else if (ch == '(') {
      paren++;
    } else if (ch == ')') {
      if (paren > 0) paren--;
    } else if (paren == 0 &&
        i + keyword.length <= input.length &&
        input.substring(i, i + keyword.length) == keyword) {
      parts.add(input.substring(start, i));
      start = i + keyword.length;
      i += keyword.length - 1;
    }
  }
  parts.add(input.substring(start));
  return parts;
}

/// Extracts link values for Kazumi `searchResult` / `chapterResult` XPaths.
/// Attribute/text expressions return their strings; element expressions such
/// as real KazumiRules' `//div/div[2]/a` return each element's `href`.
List<String> evaluateKazumiXPathLinks(KazumiHtmlNode ctx, String xpath) {
  final expr = xpath.trim();
  if (expr.isEmpty) return const [];
  final lastSeg = expr.split('/').last.trim();
  if (lastSeg.startsWith('@') ||
      lastSeg.startsWith('text()') ||
      expr.startsWith('string(') ||
      expr.startsWith('normalize-space(')) {
    return evaluateKazumiXPathStrings(ctx, expr);
  }
  final out = <String>[];
  for (final n in evaluateKazumiXPathNodes(ctx, expr)) {
    final href =
        n.attr('href') ??
        n.attr('data-href') ??
        evaluateKazumiXPathStrings(n, './/a/@href').firstOrNull;
    if (href != null && href.trim().isNotEmpty) out.add(href.trim());
  }
  return out;
}

/// Safely resolves a relative href/src URL against a page or rule base URL.
String resolveKazumiUrl(String baseUrl, String rawUrl) {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
    return trimmed;
  }
  final base = Uri.tryParse(baseUrl.trim());
  if (base == null) return trimmed;
  if (trimmed.startsWith('//')) return '${base.scheme}:$trimmed';
  return base.resolve(trimmed).toString();
}
