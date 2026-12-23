// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Clean-room pure-Rust HTML DOM parser and XPath 1.0 subset evaluator.
//!
//! Designed for declarative media/anime rules (including Kazumi XPath selectors)
//! with zero `unsafe` code and bounded stack/allocation behavior.
//!
//! Supported XPath 1.0 subset:
//! - Axes / steps: `/tag`, `//tag`, `./tag`, `tag`, `..`, `*`, `@attr`, `text()`, `node()`
//! - Predicates: `[@attr='val']`, `[@attr="val"]`, `[@attr!='val']`, `[@attr]`,
//!   `[contains(a, 'val')]`, `[starts-with(a, 'val')]`, `[ends-with(a, 'val')]`,
//!   `[not(...)]`, `[a and b]`, `[a or b]`, `[1]`..`[n]`, `[last()]`, `[last()-k]`,
//!   `[position()=k]` (`=`, `!=`, `<`, `<=`, `>`, `>=`)
//! - Union operator: `expr1 | expr2`
//! - Top-level string wrappers: `string(expr)`, `normalize-space(expr)`

use fira_types::{FiraError, Result};
use std::collections::{BTreeMap, HashSet};
use url::Url;

/// Opaque index of a node inside an [`HtmlDocument`].
pub type NodeId = usize;

/// Kind of node stored in an [`HtmlDocument`] arena.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum HtmlNodeKind {
    /// Synthetic document root.
    Document,
    /// HTML element with lowercased tag name and lowercased attribute keys.
    Element {
        /// Lowercased tag name (e.g. `"div"`, `"a"`).
        tag: String,
        /// Attribute map with lowercased keys and entity-decoded values.
        attrs: BTreeMap<String, String>,
    },
    /// Decoded text node.
    Text(String),
}

/// Node entry stored in [`HtmlDocument`].
#[derive(Debug, Clone)]
pub struct HtmlNode {
    /// Parent node index (`None` for root).
    pub parent: Option<NodeId>,
    /// Ordered child node indices.
    pub children: Vec<NodeId>,
    /// Node payload.
    pub kind: HtmlNodeKind,
}

/// Arena-allocated HTML DOM tree.
#[derive(Debug, Clone)]
pub struct HtmlDocument {
    nodes: Vec<HtmlNode>,
}

/// Result of evaluating an XPath expression.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum XPathValue {
    /// Ordered, deduplicated matched DOM nodes.
    Nodes(Vec<NodeId>),
    /// Extracted string values (e.g., from `/@href`, `/text()`, `string(...)`, `normalize-space(...)`).
    Strings(Vec<String>),
}

impl HtmlDocument {
    /// Parse an HTML string into a resilient DOM tree.
    pub fn parse(html: &str) -> Self {
        let mut doc = Self {
            nodes: vec![HtmlNode {
                parent: None,
                children: Vec::new(),
                kind: HtmlNodeKind::Document,
            }],
        };

        let bytes = html.as_bytes();
        let len = bytes.len();
        let mut pos = 0usize;
        let mut stack: Vec<NodeId> = vec![0];

        while pos < len {
            if bytes[pos] == b'<' {
                if html[pos..].starts_with("<!--") {
                    if let Some(end) = html[pos + 4..].find("-->") {
                        pos += 4 + end + 3;
                    } else {
                        break;
                    }
                    continue;
                }
                if html[pos..].starts_with("<![CDATA[") {
                    if let Some(end) = html[pos + 9..].find("]]>") {
                        let text = &html[pos + 9..pos + 9 + end];
                        if !text.is_empty() {
                            if let Some(&parent) = stack.last() {
                                doc.push_node(parent, HtmlNodeKind::Text(text.to_string()));
                            }
                        }
                        pos += 9 + end + 3;
                    } else {
                        break;
                    }
                    continue;
                }
                if html[pos..].starts_with("<!") || html[pos..].starts_with("<?") {
                    if let Some(end) = find_tag_end(html, pos + 2) {
                        pos = end + 1;
                    } else {
                        break;
                    }
                    continue;
                }
                if html[pos..].starts_with("</") {
                    if let Some(end) = find_tag_end(html, pos + 2) {
                        let closing = html[pos + 2..end].trim().to_ascii_lowercase();
                        let closing_tag = closing.split_whitespace().next().unwrap_or("");
                        if !closing_tag.is_empty() {
                            // Unwind to the nearest matching open element (leaving document root).
                            if let Some(match_idx) = stack.iter().rposition(|&nid| {
                                nid != 0 && doc.tag_name(nid) == Some(closing_tag)
                            }) {
                                stack.truncate(match_idx);
                            }
                        }
                        pos = end + 1;
                    } else {
                        break;
                    }
                    continue;
                }

                // Opening tag: must start with ASCII alphabetic after '<'.
                if pos + 1 < len && bytes[pos + 1].is_ascii_alphabetic() {
                    if let Some(end) = find_tag_end(html, pos + 1) {
                        let inner = &html[pos + 1..end];
                        let (tag, attrs, self_closing) = parse_open_tag(inner);
                        pos = end + 1;

                        if !tag.is_empty() {
                            let parent = *stack.last().unwrap_or(&0);
                            let nid = doc.push_node(
                                parent,
                                HtmlNodeKind::Element {
                                    tag: tag.clone(),
                                    attrs,
                                },
                            );

                            if tag == "script" || tag == "style" {
                                if !self_closing {
                                    let close_needle = format!("</{tag}");
                                    let lower_rest = html[pos..].to_ascii_lowercase();
                                    if let Some(close_rel) = lower_rest.find(&close_needle) {
                                        let raw_body = &html[pos..pos + close_rel];
                                        if !raw_body.is_empty() {
                                            doc.push_node(
                                                nid,
                                                HtmlNodeKind::Text(raw_body.to_string()),
                                            );
                                        }
                                        let after_tag = pos + close_rel + close_needle.len();
                                        if let Some(gt) = html[after_tag..].find('>') {
                                            pos = after_tag + gt + 1;
                                        } else {
                                            pos = len;
                                        }
                                    } else {
                                        let raw_body = &html[pos..];
                                        if !raw_body.is_empty() {
                                            doc.push_node(
                                                nid,
                                                HtmlNodeKind::Text(raw_body.to_string()),
                                            );
                                        }
                                        pos = len;
                                    }
                                }
                                continue;
                            }

                            if !self_closing && !is_void_element(&tag) {
                                stack.push(nid);
                            }
                        }
                        continue;
                    }
                }

                // Literal stray '<' treated as text.
                if let Some(&parent) = stack.last() {
                    doc.push_node(parent, HtmlNodeKind::Text("<".to_string()));
                }
                pos += 1;
            } else {
                let next_lt = html[pos..].find('<').map_or(len, |rel| pos + rel);
                let raw = &html[pos..next_lt];
                let decoded = unescape_html_entities(raw);
                if !decoded.is_empty() {
                    if let Some(&parent) = stack.last() {
                        doc.push_node(parent, HtmlNodeKind::Text(decoded));
                    }
                }
                pos = next_lt;
            }
        }

        doc
    }

    fn push_node(&mut self, parent: NodeId, kind: HtmlNodeKind) -> NodeId {
        let id = self.nodes.len();
        self.nodes.push(HtmlNode {
            parent: Some(parent),
            children: Vec::new(),
            kind,
        });
        if let Some(p) = self.nodes.get_mut(parent) {
            p.children.push(id);
        }
        id
    }

    /// Return the lowercased element tag name for `id`, if it is an element node.
    pub fn tag_name(&self, id: NodeId) -> Option<&str> {
        match self.nodes.get(id).map(|n| &n.kind) {
            Some(HtmlNodeKind::Element { tag, .. }) => Some(tag.as_str()),
            _ => None,
        }
    }

    /// Return an attribute value (case-insensitive name lookup) for an element node.
    pub fn attr(&self, id: NodeId, name: &str) -> Option<&str> {
        let key = name.to_ascii_lowercase();
        match self.nodes.get(id).map(|n| &n.kind) {
            Some(HtmlNodeKind::Element { attrs, .. }) => attrs.get(&key).map(String::as_str),
            _ => None,
        }
    }

    /// Return all attributes of an element node.
    pub fn attrs(&self, id: NodeId) -> Option<&BTreeMap<String, String>> {
        match self.nodes.get(id).map(|n| &n.kind) {
            Some(HtmlNodeKind::Element { attrs, .. }) => Some(attrs),
            _ => None,
        }
    }

    /// Return direct child node IDs.
    pub fn children(&self, id: NodeId) -> &[NodeId] {
        self.nodes
            .get(id)
            .map(|n| n.children.as_slice())
            .unwrap_or(&[])
    }

    /// Return parent node ID.
    pub fn parent(&self, id: NodeId) -> Option<NodeId> {
        self.nodes.get(id).and_then(|n| n.parent)
    }

    /// Return recursive string-value (all descendant text concatenated, matching XPath `string(.)`).
    pub fn node_text(&self, id: NodeId) -> String {
        let mut out = String::new();
        self.collect_text(id, &mut out);
        out
    }

    fn collect_text(&self, id: NodeId, out: &mut String) {
        let Some(node) = self.nodes.get(id) else {
            return;
        };
        match &node.kind {
            HtmlNodeKind::Text(t) => out.push_str(t),
            HtmlNodeKind::Document | HtmlNodeKind::Element { .. } => {
                for &child in &node.children {
                    self.collect_text(child, out);
                }
            }
        }
    }

    /// Collect all descendant element/text nodes in document order (optionally including `root`).
    fn descendants(&self, root: NodeId, include_self: bool, out: &mut Vec<NodeId>) {
        if include_self {
            out.push(root);
        }
        let mut stack = Vec::new();
        if let Some(node) = self.nodes.get(root) {
            for &c in node.children.iter().rev() {
                stack.push(c);
            }
        }
        while let Some(curr) = stack.pop() {
            out.push(curr);
            if let Some(node) = self.nodes.get(curr) {
                for &c in node.children.iter().rev() {
                    stack.push(c);
                }
            }
        }
    }

    /// Evaluate an XPath 1.0 subset expression relative to `context` (defaults to document root `0`).
    pub fn eval_xpath(&self, context: Option<NodeId>, expr: &str) -> Result<XPathValue> {
        let trimmed = expr.trim();
        if trimmed.is_empty() {
            return Err(FiraError::invalid("empty XPath expression"));
        }

        // Top-level string function wrappers: `normalize-space(...)` and `string(...)`.
        if let Some(inner) = strip_outer_call(trimmed, "normalize-space") {
            let val = if inner.is_empty() {
                self.node_text(context.unwrap_or(0))
            } else {
                self.select_first_string(context, inner)?
                    .unwrap_or_default()
            };
            return Ok(XPathValue::Strings(vec![normalize_space(&val)]));
        }
        if let Some(inner) = strip_outer_call(trimmed, "string") {
            let val = if inner.is_empty() {
                self.node_text(context.unwrap_or(0))
            } else {
                self.select_first_string(context, inner)?
                    .unwrap_or_default()
            };
            return Ok(XPathValue::Strings(vec![val]));
        }

        // Union operator `|`.
        let branches = split_top_level(trimmed, '|');
        if branches.len() > 1 {
            let mut merged_nodes: Vec<NodeId> = Vec::new();
            let mut seen_nodes: HashSet<NodeId> = HashSet::new();
            let mut merged_strings: Vec<String> = Vec::new();
            let mut any_strings = false;

            for branch in branches {
                let branch = branch.trim();
                if branch.is_empty() {
                    continue;
                }
                match self.eval_xpath(context, branch)? {
                    XPathValue::Nodes(nodes) => {
                        for n in nodes {
                            if seen_nodes.insert(n) {
                                merged_nodes.push(n);
                            }
                        }
                    }
                    XPathValue::Strings(strings) => {
                        any_strings = true;
                        merged_strings.extend(strings);
                    }
                }
            }
            if any_strings {
                for n in merged_nodes {
                    merged_strings.push(self.node_text(n));
                }
                return Ok(XPathValue::Strings(merged_strings));
            }
            merged_nodes.sort_unstable();
            return Ok(XPathValue::Nodes(merged_nodes));
        }

        let steps = parse_xpath_steps(trimmed)?;
        let ctx_node = context.unwrap_or(0);
        let mut current_nodes = if steps.is_absolute {
            vec![0]
        } else {
            vec![ctx_node]
        };

        for (step_idx, step) in steps.steps.iter().enumerate() {
            match &step.test {
                StepTest::Attribute(attr_name) => {
                    let mut out = Vec::new();
                    for &nid in &current_nodes {
                        let candidates = if step.descendant {
                            let mut d = Vec::new();
                            self.descendants(nid, true, &mut d);
                            d
                        } else {
                            vec![nid]
                        };
                        for c in candidates {
                            if attr_name == "*" {
                                if let Some(map) = self.attrs(c) {
                                    for v in map.values() {
                                        out.push(v.clone());
                                    }
                                }
                            } else if let Some(v) = self.attr(c, attr_name) {
                                out.push(v.to_string());
                            }
                        }
                    }
                    if step_idx + 1 != steps.steps.len() {
                        return Err(FiraError::invalid(
                            "attribute axis must be the final XPath step",
                        ));
                    }
                    return Ok(XPathValue::Strings(out));
                }
                StepTest::Text => {
                    let mut texts = Vec::new();
                    for &nid in &current_nodes {
                        let mut matched_nodes = Vec::new();
                        if step.descendant {
                            let mut d = Vec::new();
                            self.descendants(nid, false, &mut d);
                            for c in d {
                                if matches!(self.nodes[c].kind, HtmlNodeKind::Text(_)) {
                                    matched_nodes.push(c);
                                }
                            }
                        } else {
                            for &c in self.children(nid) {
                                if matches!(self.nodes[c].kind, HtmlNodeKind::Text(_)) {
                                    matched_nodes.push(c);
                                }
                            }
                        }
                        let filtered = self.apply_predicates(matched_nodes, &step.predicates)?;
                        for c in filtered {
                            if let HtmlNodeKind::Text(t) = &self.nodes[c].kind {
                                texts.push(t.clone());
                            }
                        }
                    }
                    if step_idx + 1 != steps.steps.len() {
                        return Err(FiraError::invalid(
                            "text() node test must be the final XPath step",
                        ));
                    }
                    return Ok(XPathValue::Strings(texts));
                }
                StepTest::SelfNode => {
                    current_nodes = self.apply_predicates(current_nodes, &step.predicates)?;
                }
                StepTest::Parent => {
                    let mut parents = Vec::new();
                    let mut seen = HashSet::new();
                    for &nid in &current_nodes {
                        if let Some(p) = self.parent(nid) {
                            if seen.insert(p) {
                                parents.push(p);
                            }
                        }
                    }
                    parents.sort_unstable();
                    current_nodes = self.apply_predicates(parents, &step.predicates)?;
                }
                StepTest::Element(target_tag) => {
                    let mut next = Vec::new();
                    let mut seen = HashSet::new();
                    for &nid in &current_nodes {
                        let mut candidates = Vec::new();
                        if step.descendant {
                            let mut d = Vec::new();
                            self.descendants(nid, false, &mut d);
                            for c in d {
                                if self.matches_element(c, target_tag) {
                                    candidates.push(c);
                                }
                            }
                        } else {
                            for &c in self.children(nid) {
                                if self.matches_element(c, target_tag) {
                                    candidates.push(c);
                                }
                            }
                        }
                        let filtered = self.apply_predicates(candidates, &step.predicates)?;
                        for c in filtered {
                            if seen.insert(c) {
                                next.push(c);
                            }
                        }
                    }
                    next.sort_unstable();
                    current_nodes = next;
                }
                StepTest::AnyNode => {
                    let mut next = Vec::new();
                    let mut seen = HashSet::new();
                    for &nid in &current_nodes {
                        let candidates: Vec<NodeId> = if step.descendant {
                            let mut d = Vec::new();
                            self.descendants(nid, false, &mut d);
                            d
                        } else {
                            self.children(nid).to_vec()
                        };
                        let filtered = self.apply_predicates(candidates, &step.predicates)?;
                        for c in filtered {
                            if seen.insert(c) {
                                next.push(c);
                            }
                        }
                    }
                    next.sort_unstable();
                    current_nodes = next;
                }
            }
        }

        Ok(XPathValue::Nodes(current_nodes))
    }

    /// Evaluate an XPath expression and return matched element/text [`NodeId`]s.
    pub fn select_nodes(&self, context: Option<NodeId>, expr: &str) -> Result<Vec<NodeId>> {
        match self.eval_xpath(context, expr)? {
            XPathValue::Nodes(nodes) => Ok(nodes),
            XPathValue::Strings(_) => Ok(Vec::new()),
        }
    }

    /// Evaluate an XPath expression and convert results into strings.
    pub fn select_strings(&self, context: Option<NodeId>, expr: &str) -> Result<Vec<String>> {
        match self.eval_xpath(context, expr)? {
            XPathValue::Strings(s) => Ok(s),
            XPathValue::Nodes(nodes) => Ok(nodes.into_iter().map(|n| self.node_text(n)).collect()),
        }
    }

    /// Evaluate an XPath expression and return the first non-empty string value (if any).
    pub fn select_first_string(
        &self,
        context: Option<NodeId>,
        expr: &str,
    ) -> Result<Option<String>> {
        let vals = self.select_strings(context, expr)?;
        if vals.is_empty() {
            return Ok(None);
        }
        // Prefer first non-empty trimmed string (common for `text()` where whitespace text nodes precede content).
        if let Some(non_empty) = vals.iter().find(|s| !s.trim().is_empty()) {
            return Ok(Some(non_empty.clone()));
        }
        Ok(vals.into_iter().next())
    }

    fn matches_element(&self, id: NodeId, target_tag: &str) -> bool {
        match self.tag_name(id) {
            Some(tag) => target_tag == "*" || tag == target_tag,
            None => false,
        }
    }

    fn apply_predicates(
        &self,
        mut nodes: Vec<NodeId>,
        predicates: &[String],
    ) -> Result<Vec<NodeId>> {
        for pred in predicates {
            let total = nodes.len();
            let mut kept = Vec::with_capacity(total);
            for (idx, &nid) in nodes.iter().enumerate() {
                if self.eval_predicate(nid, idx + 1, total, pred)? {
                    kept.push(nid);
                }
            }
            nodes = kept;
        }
        Ok(nodes)
    }

    fn eval_predicate(
        &self,
        nid: NodeId,
        position: usize,
        last: usize,
        expr: &str,
    ) -> Result<bool> {
        let expr = expr.trim();
        if expr.is_empty() {
            return Ok(true);
        }

        // Boolean OR (lowest precedence).
        let or_parts = split_keyword_top_level(expr, "or");
        if or_parts.len() > 1 {
            for part in or_parts {
                if self.eval_predicate(nid, position, last, part)? {
                    return Ok(true);
                }
            }
            return Ok(false);
        }

        // Boolean AND.
        let and_parts = split_keyword_top_level(expr, "and");
        if and_parts.len() > 1 {
            for part in and_parts {
                if !self.eval_predicate(nid, position, last, part)? {
                    return Ok(false);
                }
            }
            return Ok(true);
        }

        // Strip outer grouping parentheses if balanced.
        if let Some(inner) = strip_balanced_parens(expr) {
            return self.eval_predicate(nid, position, last, inner);
        }

        // `not(...)`.
        if let Some(inner) = strip_outer_call(expr, "not") {
            return Ok(!self.eval_predicate(nid, position, last, inner)?);
        }

        // Positional shortcut: `[1]`, `[last()]`, `[last()-1]`.
        if let Some(target_pos) = eval_numeric_position_expr(expr, last) {
            return Ok(position == target_pos);
        }

        // `contains(a, b)`, `starts-with(a, b)`, `ends-with(a, b)`.
        if let Some(inner) = strip_outer_call(expr, "contains") {
            let (lhs, rhs) = split_two_args(inner)?;
            let a = self.eval_predicate_string(nid, lhs)?;
            let b = self.eval_predicate_string(nid, rhs)?;
            return Ok(a.contains(&b));
        }
        if let Some(inner) = strip_outer_call(expr, "starts-with") {
            let (lhs, rhs) = split_two_args(inner)?;
            let a = self.eval_predicate_string(nid, lhs)?;
            let b = self.eval_predicate_string(nid, rhs)?;
            return Ok(a.starts_with(&b));
        }
        if let Some(inner) = strip_outer_call(expr, "ends-with") {
            let (lhs, rhs) = split_two_args(inner)?;
            let a = self.eval_predicate_string(nid, lhs)?;
            let b = self.eval_predicate_string(nid, rhs)?;
            return Ok(a.ends_with(&b));
        }

        // Comparisons: `!=`, `<=`, `>=`, `=`, `<`, `>`.
        for op in ["!=", "<=", ">=", "=", "<", ">"] {
            if let Some((lhs, rhs)) = split_top_level_op(expr, op) {
                let lhs = lhs.trim();
                let rhs = rhs.trim();
                // Numeric `position()` comparison.
                if lhs == "position()" {
                    if let Some(n) = eval_numeric_position_expr(rhs, last) {
                        return Ok(match op {
                            "=" => position == n,
                            "!=" => position != n,
                            "<" => position < n,
                            "<=" => position <= n,
                            ">" => position > n,
                            ">=" => position >= n,
                            _ => false,
                        });
                    }
                }
                let a = self.eval_predicate_string(nid, lhs)?;
                let b = self.eval_predicate_string(nid, rhs)?;
                return Ok(match op {
                    "=" => a == b,
                    "!=" => a != b,
                    "<" => a < b,
                    "<=" => a <= b,
                    ">" => a > b,
                    ">=" => a >= b,
                    _ => false,
                });
            }
        }

        // Attribute existence `[@href]`.
        if let Some(attr) = expr.strip_prefix('@') {
            return Ok(self.attr(nid, attr.trim()).is_some());
        }

        // Relative sub-path existence (e.g. `[a]` or `[./span]`).
        match self.eval_xpath(Some(nid), expr)? {
            XPathValue::Nodes(n) => Ok(!n.is_empty()),
            XPathValue::Strings(s) => Ok(s.iter().any(|v| !v.is_empty())),
        }
    }

    fn eval_predicate_string(&self, nid: NodeId, expr: &str) -> Result<String> {
        let expr = expr.trim();
        if let Some(lit) = unquote_literal(expr) {
            return Ok(lit);
        }
        if expr == "." || expr == "text()" {
            return Ok(self.node_text(nid));
        }
        if let Some(inner) = strip_outer_call(expr, "normalize-space") {
            let s = if inner.is_empty() {
                self.node_text(nid)
            } else {
                self.eval_predicate_string(nid, inner)?
            };
            return Ok(normalize_space(&s));
        }
        if let Some(inner) = strip_outer_call(expr, "string") {
            let s = if inner.is_empty() {
                self.node_text(nid)
            } else {
                self.eval_predicate_string(nid, inner)?
            };
            return Ok(s);
        }
        if let Some(attr) = expr.strip_prefix('@') {
            return Ok(self.attr(nid, attr.trim()).unwrap_or("").to_string());
        }
        Ok(self
            .select_first_string(Some(nid), expr)?
            .unwrap_or_default())
    }
}

/// Normalize whitespace per XPath `normalize-space()`.
pub fn normalize_space(s: &str) -> String {
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Resolve a possibly relative URL against `base_url`, allowing only `http://` and `https://`.
pub fn resolve_relative_url(base_url: &str, raw_href: &str) -> Option<String> {
    let href = raw_href.trim();
    if href.is_empty() || href.starts_with('#') {
        return None;
    }
    let lower = href.to_ascii_lowercase();
    if lower.starts_with("javascript:")
        || lower.starts_with("data:")
        || lower.starts_with("vbscript:")
        || lower.starts_with("mailto:")
        || lower.starts_with("file:")
    {
        return None;
    }
    let base = Url::parse(base_url.trim()).ok()?;
    let resolved = if href.starts_with("//") {
        Url::parse(&format!("{}:{href}", base.scheme())).ok()?
    } else {
        base.join(href).ok()?
    };
    if matches!(resolved.scheme(), "http" | "https") {
        Some(resolved.to_string())
    } else {
        None
    }
}

#[derive(Debug)]
struct ParsedPath {
    is_absolute: bool,
    steps: Vec<XPathStep>,
}

#[derive(Debug)]
struct XPathStep {
    descendant: bool,
    test: StepTest,
    predicates: Vec<String>,
}

#[derive(Debug)]
enum StepTest {
    Element(String),
    Attribute(String),
    Text,
    AnyNode,
    SelfNode,
    Parent,
}

fn parse_xpath_steps(expr: &str) -> Result<ParsedPath> {
    let bytes = expr.as_bytes();
    let len = bytes.len();
    let mut i = 0usize;
    let is_absolute = expr.starts_with('/');
    let mut steps = Vec::new();

    while i < len {
        let mut descendant = false;
        if bytes[i] == b'/' {
            if i + 1 < len && bytes[i + 1] == b'/' {
                descendant = true;
                i += 2;
            } else {
                i += 1;
            }
        }
        if i >= len {
            break;
        }

        // Read step segment up to next top-level '/'.
        let start = i;
        let mut bracket_depth = 0usize;
        let mut paren_depth = 0usize;
        let mut quote: Option<u8> = None;
        while i < len {
            let b = bytes[i];
            if let Some(q) = quote {
                if b == q {
                    quote = None;
                }
            } else {
                match b {
                    b'\'' | b'"' => quote = Some(b),
                    b'[' => bracket_depth += 1,
                    b']' => bracket_depth = bracket_depth.saturating_sub(1),
                    b'(' => paren_depth += 1,
                    b')' => paren_depth = paren_depth.saturating_sub(1),
                    b'/' if bracket_depth == 0 && paren_depth == 0 => break,
                    _ => {}
                }
            }
            i += 1;
        }

        let raw_step = expr[start..i].trim();
        if raw_step.is_empty() {
            continue;
        }

        let (head, predicates) = split_step_predicates(raw_step)?;
        let test = if head == "." {
            StepTest::SelfNode
        } else if head == ".." {
            StepTest::Parent
        } else if head == "text()" {
            StepTest::Text
        } else if head == "node()" {
            StepTest::AnyNode
        } else if let Some(attr) = head.strip_prefix('@') {
            let attr = attr.trim();
            if attr.is_empty() {
                return Err(FiraError::invalid("empty attribute name in XPath"));
            }
            StepTest::Attribute(attr.to_ascii_lowercase())
        } else if let Some(rest) = head.strip_prefix("descendant::") {
            descendant = true;
            StepTest::Element(rest.trim().to_ascii_lowercase())
        } else if let Some(rest) = head.strip_prefix("child::") {
            StepTest::Element(rest.trim().to_ascii_lowercase())
        } else {
            StepTest::Element(head.to_ascii_lowercase())
        };

        steps.push(XPathStep {
            descendant,
            test,
            predicates,
        });
    }

    if steps.is_empty() {
        return Err(FiraError::invalid(format!("invalid XPath: {expr}")));
    }

    Ok(ParsedPath { is_absolute, steps })
}

fn split_step_predicates(raw: &str) -> Result<(&str, Vec<String>)> {
    let bytes = raw.as_bytes();
    let len = bytes.len();
    let mut head_end = len;
    let mut predicates = Vec::new();
    let mut i = 0usize;
    let mut quote: Option<u8> = None;

    while i < len {
        let b = bytes[i];
        if let Some(q) = quote {
            if b == q {
                quote = None;
            }
            i += 1;
            continue;
        }
        if b == b'\'' || b == b'"' {
            quote = Some(b);
            i += 1;
            continue;
        }
        if b == b'[' {
            if head_end == len {
                head_end = i;
            }
            let pred_start = i + 1;
            let mut depth = 1usize;
            i += 1;
            while i < len && depth > 0 {
                let c = bytes[i];
                if let Some(q) = quote {
                    if c == q {
                        quote = None;
                    }
                } else if c == b'\'' || c == b'"' {
                    quote = Some(c);
                } else if c == b'[' {
                    depth += 1;
                } else if c == b']' {
                    depth -= 1;
                }
                i += 1;
            }
            if depth != 0 {
                return Err(FiraError::invalid(format!(
                    "unclosed predicate bracket in XPath step: {raw}"
                )));
            }
            predicates.push(raw[pred_start..i - 1].trim().to_string());
        } else {
            i += 1;
        }
    }

    Ok((raw[..head_end].trim(), predicates))
}

fn find_tag_end(html: &str, from: usize) -> Option<usize> {
    let bytes = html.as_bytes();
    let mut quote: Option<u8> = None;
    let mut i = from;
    while i < bytes.len() {
        let b = bytes[i];
        if let Some(q) = quote {
            if b == q {
                quote = None;
            }
        } else if b == b'\'' || b == b'"' {
            quote = Some(b);
        } else if b == b'>' {
            return Some(i);
        }
        i += 1;
    }
    None
}

fn parse_open_tag(inner: &str) -> (String, BTreeMap<String, String>, bool) {
    let trimmed = inner.trim();
    let (body, self_closing) = match trimmed.strip_suffix('/') {
        Some(rest) => (rest.trim_end(), true),
        None => (trimmed, false),
    };
    let bytes = body.as_bytes();
    let len = bytes.len();
    let mut i = 0usize;

    while i < len && !bytes[i].is_ascii_whitespace() && bytes[i] != b'/' {
        i += 1;
    }
    let tag = body[..i].to_ascii_lowercase();
    let mut attrs = BTreeMap::new();

    while i < len {
        while i < len && (bytes[i].is_ascii_whitespace() || bytes[i] == b'/') {
            i += 1;
        }
        if i >= len {
            break;
        }
        let name_start = i;
        while i < len && !bytes[i].is_ascii_whitespace() && bytes[i] != b'=' && bytes[i] != b'/' {
            i += 1;
        }
        let name = body[name_start..i].to_ascii_lowercase();
        while i < len && bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        let value = if i < len && bytes[i] == b'=' {
            i += 1;
            while i < len && bytes[i].is_ascii_whitespace() {
                i += 1;
            }
            if i < len && (bytes[i] == b'"' || bytes[i] == b'\'') {
                let q = bytes[i];
                i += 1;
                let val_start = i;
                while i < len && bytes[i] != q {
                    i += 1;
                }
                let raw_val = &body[val_start..i];
                if i < len {
                    i += 1;
                }
                unescape_html_entities(raw_val)
            } else {
                let val_start = i;
                while i < len && !bytes[i].is_ascii_whitespace() {
                    i += 1;
                }
                unescape_html_entities(&body[val_start..i])
            }
        } else {
            String::new()
        };
        if !name.is_empty() {
            attrs.insert(name, value);
        }
    }

    (tag, attrs, self_closing)
}

fn is_void_element(tag: &str) -> bool {
    matches!(
        tag,
        "area"
            | "base"
            | "br"
            | "col"
            | "embed"
            | "hr"
            | "img"
            | "input"
            | "link"
            | "meta"
            | "param"
            | "source"
            | "track"
            | "wbr"
    )
}

/// Decode common HTML character references (`&amp;`, `&lt;`, `&gt;`, `&quot;`, `&#39;`, `&#NNN;`, `&#xHHH;`).
pub fn unescape_html_entities(input: &str) -> String {
    if !input.contains('&') {
        return input.to_string();
    }
    let mut out = String::with_capacity(input.len());
    let mut rest = input;
    while let Some(amp) = rest.find('&') {
        out.push_str(&rest[..amp]);
        rest = &rest[amp + 1..];
        if let Some(semi) = rest.find(';') {
            if semi <= 12 {
                let ent = &rest[..semi];
                let decoded = match ent {
                    "amp" => Some("&".to_string()),
                    "lt" => Some("<".to_string()),
                    "gt" => Some(">".to_string()),
                    "quot" => Some("\"".to_string()),
                    "apos" => Some("'".to_string()),
                    "nbsp" => Some(" ".to_string()),
                    s if s.starts_with("#x") || s.starts_with("#X") => {
                        u32::from_str_radix(&s[2..], 16)
                            .ok()
                            .and_then(char::from_u32)
                            .map(|c| c.to_string())
                    }
                    s if s.starts_with('#') => s[1..]
                        .parse::<u32>()
                        .ok()
                        .and_then(char::from_u32)
                        .map(|c| c.to_string()),
                    _ => None,
                };
                if let Some(d) = decoded {
                    out.push_str(&d);
                    rest = &rest[semi + 1..];
                    continue;
                }
            }
        }
        out.push('&');
    }
    out.push_str(rest);
    out
}

fn strip_outer_call<'a>(expr: &'a str, fn_name: &str) -> Option<&'a str> {
    let rest = expr.strip_prefix(fn_name)?.trim_start();
    if !rest.starts_with('(') || !rest.ends_with(')') {
        return None;
    }
    let inner = strip_balanced_parens(rest)?;
    Some(inner.trim())
}

fn strip_balanced_parens(expr: &str) -> Option<&str> {
    let bytes = expr.as_bytes();
    if bytes.first() != Some(&b'(') || bytes.last() != Some(&b')') {
        return None;
    }
    let mut depth = 0usize;
    let mut quote: Option<u8> = None;
    for (idx, &b) in bytes.iter().enumerate() {
        if let Some(q) = quote {
            if b == q {
                quote = None;
            }
        } else if b == b'\'' || b == b'"' {
            quote = Some(b);
        } else if b == b'(' {
            depth += 1;
        } else if b == b')' {
            depth = depth.saturating_sub(1);
            if depth == 0 && idx + 1 < bytes.len() {
                return None;
            }
        }
    }
    if depth == 0 {
        Some(&expr[1..expr.len() - 1])
    } else {
        None
    }
}

fn split_top_level(expr: &str, delim: char) -> Vec<&str> {
    let bytes = expr.as_bytes();
    let delim_b = delim as u8;
    let mut out = Vec::new();
    let mut start = 0usize;
    let mut bracket = 0usize;
    let mut paren = 0usize;
    let mut quote: Option<u8> = None;

    for (i, &b) in bytes.iter().enumerate() {
        if let Some(q) = quote {
            if b == q {
                quote = None;
            }
        } else if b == b'\'' || b == b'"' {
            quote = Some(b);
        } else if b == b'[' {
            bracket += 1;
        } else if b == b']' {
            bracket = bracket.saturating_sub(1);
        } else if b == b'(' {
            paren += 1;
        } else if b == b')' {
            paren = paren.saturating_sub(1);
        } else if b == delim_b && bracket == 0 && paren == 0 {
            out.push(&expr[start..i]);
            start = i + 1;
        }
    }
    out.push(&expr[start..]);
    out
}

fn split_two_args(inner: &str) -> Result<(&str, &str)> {
    let parts = split_top_level(inner, ',');
    if parts.len() != 2 {
        return Err(FiraError::invalid(format!(
            "XPath function expects 2 arguments: {inner}"
        )));
    }
    Ok((parts[0].trim(), parts[1].trim()))
}

fn split_top_level_op<'a>(expr: &'a str, op: &str) -> Option<(&'a str, &'a str)> {
    let bytes = expr.as_bytes();
    let op_bytes = op.as_bytes();
    let mut bracket = 0usize;
    let mut paren = 0usize;
    let mut quote: Option<u8> = None;
    let mut i = 0usize;

    while i + op_bytes.len() <= bytes.len() {
        let b = bytes[i];
        if let Some(q) = quote {
            if b == q {
                quote = None;
            }
            i += 1;
            continue;
        }
        match b {
            b'\'' | b'"' => quote = Some(b),
            b'[' => bracket += 1,
            b']' => bracket = bracket.saturating_sub(1),
            b'(' => paren += 1,
            b')' => paren = paren.saturating_sub(1),
            _ if bracket == 0 && paren == 0 && &bytes[i..i + op_bytes.len()] == op_bytes => {
                // Avoid matching `=` inside `!=`, `<=`, `>=`.
                if op == "=" && i > 0 && matches!(bytes[i - 1], b'!' | b'<' | b'>') {
                    i += 1;
                    continue;
                }
                if (op == "<" || op == ">") && bytes.get(i + 1) == Some(&b'=') {
                    i += 1;
                    continue;
                }
                return Some((&expr[..i], &expr[i + op_bytes.len()..]));
            }
            _ => {}
        }
        i += 1;
    }
    None
}

fn split_keyword_top_level<'a>(expr: &'a str, kw: &str) -> Vec<&'a str> {
    let bytes = expr.as_bytes();
    let kw_bytes = kw.as_bytes();
    let mut out = Vec::new();
    let mut start = 0usize;
    let mut bracket = 0usize;
    let mut paren = 0usize;
    let mut quote: Option<u8> = None;
    let mut i = 0usize;

    while i + kw_bytes.len() <= bytes.len() {
        let b = bytes[i];
        if let Some(q) = quote {
            if b == q {
                quote = None;
            }
            i += 1;
            continue;
        }
        match b {
            b'\'' | b'"' => quote = Some(b),
            b'[' => bracket += 1,
            b']' => bracket = bracket.saturating_sub(1),
            b'(' => paren += 1,
            b')' => paren = paren.saturating_sub(1),
            _ if bracket == 0 && paren == 0 && &bytes[i..i + kw_bytes.len()] == kw_bytes => {
                let prev_ws = i > 0 && bytes[i - 1].is_ascii_whitespace();
                let next_ws = bytes
                    .get(i + kw_bytes.len())
                    .is_some_and(u8::is_ascii_whitespace);
                if prev_ws && next_ws {
                    out.push(expr[start..i].trim());
                    i += kw_bytes.len();
                    start = i;
                    continue;
                }
            }
            _ => {}
        }
        i += 1;
    }
    out.push(expr[start..].trim());
    out
}

fn unquote_literal(s: &str) -> Option<String> {
    if s.len() >= 2
        && ((s.starts_with('\'') && s.ends_with('\'')) || (s.starts_with('"') && s.ends_with('"')))
    {
        Some(s[1..s.len() - 1].to_string())
    } else {
        None
    }
}

fn eval_numeric_position_expr(expr: &str, last: usize) -> Option<usize> {
    let clean: String = expr.chars().filter(|c| !c.is_whitespace()).collect();
    if let Ok(n) = clean.parse::<usize>() {
        return Some(n);
    }
    if clean == "last()" {
        return Some(last);
    }
    if let Some(rest) = clean.strip_prefix("last()-") {
        let offset = rest.parse::<usize>().ok()?;
        return last.checked_sub(offset);
    }
    None
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;

    const SAMPLE_HTML: &str = r#"
    <!DOCTYPE html>
    <html>
      <head><title>Anime Catalog</title></head>
      <body>
        <div class="search-results">
          <ul class="list-box">
            <li class="item featured" data-id="101">
              <a href="/anime/101" title="Starlight Odyssey">
                <img data-src="//cdn.example.invalid/101.jpg" src="/placeholder.png" />
                <span class="title">  Starlight &amp; Odyssey  </span>
              </a>
            </li>
            <li class="item" data-id="202">
              <a href="/anime/202" title="Sky Chronicle">
                <span class="title">Sky Chronicle</span>
              </a>
            </li>
            <li class="item promo" data-id="303">
              <a href="/anime/303" title="Solaris">
                <span class="title">Solaris</span>
              </a>
            </li>
          </ul>
        </div>
        <div class="roads">
          <ul class="ep-list">
            <li><a href="/play/101-1">EP 01</a></li>
            <li><a href="/play/101-2">EP 02</a></li>
          </ul>
          <ul class="ep-list">
            <li><a href="/play/101-b1">HD 01</a></li>
          </ul>
        </div>
      </body>
    </html>
    "#;

    #[test]
    fn evaluates_axes_predicates_positions_and_unions() {
        let doc = HtmlDocument::parse(SAMPLE_HTML);

        let items = doc
            .select_nodes(None, "//ul[@class='list-box']/li[contains(@class,'item')]")
            .unwrap();
        assert_eq!(items.len(), 3);

        let first_title = doc
            .select_first_string(Some(items[0]), "normalize-space(.//span[@class='title'])")
            .unwrap();
        assert_eq!(first_title.as_deref(), Some("Starlight & Odyssey"));

        let first_href = doc
            .select_first_string(Some(items[0]), "./a/@href")
            .unwrap();
        assert_eq!(first_href.as_deref(), Some("/anime/101"));

        let img_src = doc
            .select_first_string(Some(items[0]), ".//img/@data-src")
            .unwrap();
        assert_eq!(img_src.as_deref(), Some("//cdn.example.invalid/101.jpg"));

        // Positional [2] and [last()].
        let second = doc
            .select_first_string(None, "//ul[@class='list-box']/li[2]/a/@title")
            .unwrap();
        assert_eq!(second.as_deref(), Some("Sky Chronicle"));

        let last = doc
            .select_first_string(None, "//ul[@class='list-box']/li[last()]/a/span/text()")
            .unwrap();
        assert_eq!(last.as_deref(), Some("Solaris"));

        // starts-with + parent axis `..`.
        let sw = doc
            .select_nodes(None, "//a[starts-with(@href, '/anime/2')]/..")
            .unwrap();
        assert_eq!(sw.len(), 1);
        assert_eq!(doc.attr(sw[0], "data-id"), Some("202"));

        // Union `|`.
        let union = doc
            .select_strings(
                None,
                "//li[@data-id='101']/a/@title | //li[@data-id='303']/a/@title",
            )
            .unwrap();
        assert_eq!(union, vec!["Starlight Odyssey", "Solaris"]);

        // string() wrapper.
        let str_val = doc
            .select_first_string(None, "string(//ul[@class='ep-list'][1]/li[2]/a)")
            .unwrap();
        assert_eq!(str_val.as_deref(), Some("EP 02"));
    }

    #[test]
    fn resolves_relative_urls_and_rejects_unsafe_schemes() {
        assert_eq!(
            resolve_relative_url("https://anime.example.invalid/list/1", "/play/101-1").as_deref(),
            Some("https://anime.example.invalid/play/101-1")
        );
        assert_eq!(
            resolve_relative_url(
                "https://anime.example.invalid/",
                "//cdn.example.invalid/a.m3u8"
            )
            .as_deref(),
            Some("https://cdn.example.invalid/a.m3u8")
        );
        assert!(
            resolve_relative_url("https://anime.example.invalid/", "javascript:void(0)").is_none()
        );
        assert!(
            resolve_relative_url("https://anime.example.invalid/", "file:///etc/passwd").is_none()
        );
    }
}
