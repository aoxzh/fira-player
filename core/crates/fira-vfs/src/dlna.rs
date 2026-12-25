// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! DLNA / UPnP MediaServer `ContentDirectory:1` 浏览客户端（SRC-07）。
//!
//! 支持解析 UPnP 设备描述 XML、构造标准 `ContentDirectory:1#Browse` SOAP 请求、
//! 解包 SOAP `<Result>` 内嵌转义的 DIDL-Lite XML，并自动优选视频流 `<res>` 资源与封面图。

use fira_types::{ErrorCode, FiraError, Result};
use quick_xml::events::Event;
use quick_xml::Reader;
use reqwest::header::{HeaderValue, CONTENT_TYPE};
use std::time::Duration;
use url::Url;

/// UPnP `ContentDirectory:1` 服务类型 URN。
pub const CONTENT_DIRECTORY_SERVICE_TYPE: &str = "urn:schemas-upnp-org:service:ContentDirectory:1";
/// SOAPAction 请求头值（带双引号）。
pub const CONTENT_DIRECTORY_BROWSE_ACTION: &str =
    "\"urn:schemas-upnp-org:service:ContentDirectory:1#Browse\"";

/// 解析自 UPnP 设备描述 XML 的 DLNA 媒体服务器信息。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DlnaMediaServer {
    /// 设备唯一标识（如 `uuid:...`）。
    pub udn: String,
    /// 显示名称（`<friendlyName>`）。
    pub friendly_name: String,
    /// 厂商名称（`<manufacturer>`，可选）。
    pub manufacturer: Option<String>,
    /// 型号名称（`<modelName>`，可选）。
    pub model_name: Option<String>,
    /// 规范化基础 URL（用于解析相对路径）。
    pub base_url: String,
    /// 已解析为绝对地址的 `ContentDirectory:1` 控制端点 URL。
    pub content_directory_control_url: String,
}

/// DIDL-Lite 中的单个目录（`<container>`）或媒体条目（`<item>`）。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DlnaBrowseItem {
    /// 对象 ID（根容器通常为 `"0"`）。
    pub object_id: String,
    /// 父容器 ID。
    pub parent_id: String,
    /// 标题（`<dc:title>`）。
    pub title: String,
    /// 是否为可展开的目录容器。
    pub is_container: bool,
    /// 子项数量（仅部分服务器的 `<container childCount="...">` 提供）。
    pub child_count: Option<u64>,
    /// UPnP 类别（如 `object.item.videoItem.movie`）。
    pub upnp_class: Option<String>,
    /// 优选媒体流直链 URL（来自最佳 `<res>`）。
    pub stream_url: Option<String>,
    /// 优选资源的 MIME 类型（如 `video/x-matroska`）。
    pub mime_type: Option<String>,
    /// 文件大小（字节）。
    pub size_bytes: Option<u64>,
    /// 播放时长（毫秒）。
    pub duration_ms: Option<u64>,
    /// 视频分辨率 `(width, height)`。
    pub resolution: Option<(u32, u32)>,
    /// 封面 / 海报图片 URL（`<upnp:albumArtURI>` 或回退图片 `<res>`）。
    pub album_art_url: Option<String>,
}

/// 单次 `Browse` 分页响应。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct DlnaBrowsePage {
    /// 本页返回的目录或媒体条目。
    pub items: Vec<DlnaBrowseItem>,
    /// 服务器本次返回的条目数（`<NumberReturned>`）。
    pub number_returned: u64,
    /// 匹配的总条目数（`<TotalMatches>`）。
    pub total_matches: u64,
    /// 容器更新 ID（`<UpdateID>`，可选）。
    pub update_id: Option<String>,
}

/// 轻量异步 DLNA MediaServer 浏览客户端。
#[derive(Clone)]
pub struct DlnaBrowserClient {
    client: reqwest::Client,
}

impl DlnaBrowserClient {
    /// 使用默认超时与 User-Agent 创建客户端。
    pub fn new() -> Result<Self> {
        let client = reqwest::Client::builder()
            .user_agent(concat!("FiraPlayer/", env!("CARGO_PKG_VERSION")))
            .timeout(Duration::from_secs(15))
            .build()
            .map_err(|e| FiraError::internal(format!("dlna: failed to build HTTP client: {e}")))?;
        Ok(Self { client })
    }

    /// 使用自定义 `reqwest::Client` 构造客户端。
    pub fn with_client(client: reqwest::Client) -> Self {
        Self { client }
    }

    /// 拉取并解析 UPnP 设备描述 XML（例如 SSDP `LOCATION` 指向的 `desc.xml`）。
    pub async fn fetch_device_description(&self, description_url: &str) -> Result<DlnaMediaServer> {
        let resp = self.client.get(description_url).send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!(
                    "dlna: fetch description failed: {}",
                    crate::redact_url_credentials(&e.to_string())
                ),
            )
        })?;
        if !resp.status().is_success() {
            return Err(FiraError::new(
                ErrorCode::Network,
                format!("dlna: device description HTTP {}", resp.status()),
            ));
        }
        let body = resp.text().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("dlna: read description body failed: {e}"),
            )
        })?;
        parse_device_description_xml(description_url, &body)
    }

    /// 调用 `ContentDirectory:1#Browse`（`BrowseDirectChildren`）列出指定容器的子项。
    pub async fn browse_children(
        &self,
        control_url: &str,
        object_id: &str,
        start_index: u32,
        requested_count: u32,
    ) -> Result<DlnaBrowsePage> {
        let envelope = build_browse_soap_envelope(object_id, start_index, requested_count);
        let resp = self
            .client
            .post(control_url)
            .header(
                CONTENT_TYPE,
                HeaderValue::from_static("text/xml; charset=\"utf-8\""),
            )
            .header(
                "SOAPAction",
                HeaderValue::from_static(CONTENT_DIRECTORY_BROWSE_ACTION),
            )
            .body(envelope)
            .send()
            .await
            .map_err(|e| {
                FiraError::new(
                    ErrorCode::Network,
                    format!(
                        "dlna: browse SOAP request failed: {}",
                        crate::redact_url_credentials(&e.to_string())
                    ),
                )
            })?;

        let status = resp.status();
        let body = resp.text().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("dlna: read browse response failed: {e}"),
            )
        })?;

        if !status.is_success() {
            return Err(FiraError::new(
                ErrorCode::Network,
                format!(
                    "dlna: browse SOAP HTTP {status}: {}",
                    body.chars().take(240).collect::<String>()
                ),
            ));
        }

        extract_browse_response(&body)
    }
}

/// 构造标准 UPnP `ContentDirectory:1#Browse` SOAP 1.1 请求体。
pub fn build_browse_soap_envelope(
    object_id: &str,
    start_index: u32,
    requested_count: u32,
) -> String {
    let escaped_id = escape_xml_text(object_id);
    format!(
        r#"<?xml version="1.0" encoding="utf-8"?>
<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
  <s:Body>
    <u:Browse xmlns:u="{CONTENT_DIRECTORY_SERVICE_TYPE}">
      <ObjectID>{escaped_id}</ObjectID>
      <BrowseFlag>BrowseDirectChildren</BrowseFlag>
      <Filter>*</Filter>
      <StartingIndex>{start_index}</StartingIndex>
      <RequestedCount>{requested_count}</RequestedCount>
      <SortCriteria></SortCriteria>
    </u:Browse>
  </s:Body>
</s:Envelope>"#
    )
}

/// 解析 UPnP 设备描述 XML，提取基础信息与 `ContentDirectory:1` 的绝对 `controlURL`。
pub fn parse_device_description_xml(base_url: &str, xml: &str) -> Result<DlnaMediaServer> {
    let mut reader = Reader::from_str(xml);
    reader.config_mut().trim_text(false);

    let mut stack: Vec<String> = Vec::new();
    let mut current_text = String::new();

    let mut url_base: Option<String> = None;
    let mut friendly_name: Option<String> = None;
    let mut manufacturer: Option<String> = None;
    let mut model_name: Option<String> = None;
    let mut udn: Option<String> = None;

    let mut in_service = false;
    let mut cur_service_type = String::new();
    let mut cur_control_url = String::new();
    let mut content_dir_control: Option<String> = None;
    let mut device_depth: usize = 0;

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let local = local_name_lower(e.name().as_ref());
                if local == "device" {
                    device_depth += 1;
                } else if local == "service" {
                    in_service = true;
                    cur_service_type.clear();
                    cur_control_url.clear();
                }
                current_text.clear();
                stack.push(local);
            }
            Ok(Event::Text(e)) => push_text(&mut current_text, e.into_inner()),
            Ok(Event::GeneralRef(e)) => push_entity(&mut current_text, &e.into_inner()),
            Ok(Event::CData(e)) => current_text.push_str(&e.into_inner()),
            Ok(Event::End(_)) => {
                let text = current_text.trim().to_string();
                current_text.clear();
                let tag = stack.pop().unwrap_or_default();

                if !text.is_empty() {
                    if tag == "urlbase" && url_base.is_none() {
                        url_base = Some(text);
                    } else if in_service {
                        match tag.as_str() {
                            "servicetype" => cur_service_type = text,
                            "controlurl" => cur_control_url = text,
                            _ => {}
                        }
                    } else if device_depth == 1 {
                        match tag.as_str() {
                            "friendlyname" if friendly_name.is_none() => friendly_name = Some(text),
                            "manufacturer" if manufacturer.is_none() => manufacturer = Some(text),
                            "modelname" if model_name.is_none() => model_name = Some(text),
                            "udn" if udn.is_none() => udn = Some(text),
                            _ => {}
                        }
                    }
                }

                if tag == "service" {
                    if content_dir_control.is_none()
                        && is_content_directory_service(&cur_service_type)
                        && !cur_control_url.is_empty()
                    {
                        content_dir_control = Some(cur_control_url.clone());
                    }
                    in_service = false;
                } else if tag == "device" {
                    device_depth = device_depth.saturating_sub(1);
                }
            }
            Ok(Event::Eof) => break,
            Err(err) => {
                return Err(FiraError::new(
                    ErrorCode::Decode,
                    format!("dlna: invalid device description XML: {err}"),
                ));
            }
            _ => {}
        }
    }

    let raw_control = content_dir_control.ok_or_else(|| {
        FiraError::not_found("dlna: device does not expose ContentDirectory:1 service")
    })?;

    let effective_base = url_base.as_deref().unwrap_or(base_url).trim();
    let parsed_base = Url::parse(effective_base).map_err(|e| {
        FiraError::invalid(format!("dlna: invalid base URL '{effective_base}': {e}"))
    })?;
    let resolved_control = parsed_base.join(raw_control.trim()).map_err(|e| {
        FiraError::invalid(format!("dlna: invalid controlURL '{raw_control}': {e}"))
    })?;

    Ok(DlnaMediaServer {
        udn: udn.unwrap_or_default(),
        friendly_name: friendly_name.unwrap_or_else(|| {
            parsed_base
                .host_str()
                .unwrap_or("DLNA Media Server")
                .to_string()
        }),
        manufacturer,
        model_name,
        base_url: parsed_base.to_string(),
        content_directory_control_url: resolved_control.to_string(),
    })
}

/// 解析完整的 `BrowseResponse` SOAP XML（自动解包 `<Result>` 中转义的 DIDL-Lite XML）。
pub fn extract_browse_response(soap_xml: &str) -> Result<DlnaBrowsePage> {
    let mut reader = Reader::from_str(soap_xml);
    reader.config_mut().trim_text(false);

    let mut stack: Vec<String> = Vec::new();
    let mut current_text = String::new();
    let mut result_xml: Option<String> = None;
    let mut number_returned: u64 = 0;
    let mut total_matches: u64 = 0;
    let mut update_id: Option<String> = None;
    let mut fault_string: Option<String> = None;

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let local = local_name_lower(e.name().as_ref());
                current_text.clear();
                stack.push(local);
            }
            Ok(Event::Text(e)) => push_text(&mut current_text, e.into_inner()),
            Ok(Event::GeneralRef(e)) => push_entity(&mut current_text, &e.into_inner()),
            Ok(Event::CData(e)) => current_text.push_str(&e.into_inner()),
            Ok(Event::End(_)) => {
                let text = current_text.trim().to_string();
                current_text.clear();
                let tag = stack.pop().unwrap_or_default();

                if !text.is_empty() {
                    match tag.as_str() {
                        "result" => result_xml = Some(text),
                        "numberreturned" => number_returned = text.parse::<u64>().unwrap_or(0),
                        "totalmatches" => total_matches = text.parse::<u64>().unwrap_or(0),
                        "updateid" => update_id = Some(text),
                        "faultstring" | "errordescription" => fault_string = Some(text),
                        _ => {}
                    }
                }
            }
            Ok(Event::Eof) => break,
            Err(err) => {
                return Err(FiraError::new(
                    ErrorCode::Decode,
                    format!("dlna: invalid SOAP BrowseResponse XML: {err}"),
                ));
            }
            _ => {}
        }
    }

    if let Some(fault) = fault_string {
        return Err(FiraError::new(
            ErrorCode::Network,
            format!("dlna: SOAP Browse fault: {fault}"),
        ));
    }

    let items = match result_xml {
        Some(ref didl) => parse_didl_lite_xml(didl)?,
        None => Vec::new(),
    };

    if number_returned == 0 && !items.is_empty() {
        number_returned = items.len() as u64;
    }
    if total_matches < number_returned {
        total_matches = number_returned;
    }

    Ok(DlnaBrowsePage {
        items,
        number_returned,
        total_matches,
        update_id,
    })
}

#[derive(Debug, Clone)]
struct ResCandidate {
    url: String,
    mime_type: Option<String>,
    size_bytes: Option<u64>,
    duration_ms: Option<u64>,
    resolution: Option<(u32, u32)>,
    is_transcoded: bool,
    is_thumbnail: bool,
}

impl ResCandidate {
    fn video_rank(&self) -> (u8, u64, u64, u8) {
        let mime_tier = match self.mime_type.as_deref() {
            Some(m) if m.starts_with("video/") => 3,
            Some(m) if m.starts_with("audio/") => 2,
            Some(m) if m.starts_with("image/") || m.starts_with("text/") => 0,
            _ => 1,
        };
        let pixels = self
            .resolution
            .map(|(w, h)| u64::from(w) * u64::from(h))
            .unwrap_or(0);
        let size = self.size_bytes.unwrap_or(0);
        let original_bonus = u8::from(!self.is_transcoded && !self.is_thumbnail);
        (mime_tier, pixels, size, original_bonus)
    }
}

/// 解析 DIDL-Lite XML（也容错接受完整 SOAP `BrowseResponse` 包裹的转义 DIDL-Lite）。
pub fn parse_didl_lite_xml(didl_xml: &str) -> Result<Vec<DlnaBrowseItem>> {
    let trimmed = didl_xml.trim();
    if trimmed.is_empty() {
        return Ok(Vec::new());
    }

    // 若传入的是外层 SOAP BrowseResponse，则先解包 `<Result>`
    if trimmed.contains("BrowseResponse") && trimmed.contains("<Result>") {
        return Ok(extract_browse_response(trimmed)?.items);
    }

    let mut reader = Reader::from_str(trimmed);
    reader.config_mut().trim_text(false);

    let mut stack: Vec<String> = Vec::new();
    let mut current_text = String::new();
    let mut items = Vec::new();

    let mut current_item: Option<DlnaBrowseItem> = None;
    let mut current_res_list: Vec<ResCandidate> = Vec::new();
    let mut pending_res: Option<ResCandidate> = None;

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let local = local_name_lower(e.name().as_ref());
                current_text.clear();

                if local == "container" || local == "item" {
                    let mut object_id = String::new();
                    let mut parent_id = String::new();
                    let mut child_count = None;
                    for attr in e.attributes().flatten() {
                        let k = local_name_lower(attr.key.as_ref());
                        let v = decode_attr_value(&attr.value);
                        match k.as_str() {
                            "id" => object_id = v,
                            "parentid" => parent_id = v,
                            "childcount" => child_count = v.parse::<u64>().ok(),
                            _ => {}
                        }
                    }
                    current_item = Some(DlnaBrowseItem {
                        object_id,
                        parent_id,
                        title: String::new(),
                        is_container: local == "container",
                        child_count,
                        upnp_class: None,
                        stream_url: None,
                        mime_type: None,
                        size_bytes: None,
                        duration_ms: None,
                        resolution: None,
                        album_art_url: None,
                    });
                    current_res_list.clear();
                } else if local == "res" && current_item.is_some() {
                    let mut mime_type = None;
                    let mut size_bytes = None;
                    let mut duration_ms = None;
                    let mut resolution = None;
                    let mut is_transcoded = false;
                    let mut is_thumbnail = false;

                    for attr in e.attributes().flatten() {
                        let k = local_name_lower(attr.key.as_ref());
                        let v = decode_attr_value(&attr.value);
                        match k.as_str() {
                            "protocolinfo" => {
                                mime_type = extract_mime_from_protocol_info(&v);
                                let up = v.to_ascii_uppercase();
                                is_transcoded = up.contains("DLNA.ORG_CI=1");
                                is_thumbnail = up.contains("JPEG_TN") || up.contains("PNG_TN");
                            }
                            "size" => size_bytes = v.parse::<u64>().ok(),
                            "duration" => duration_ms = parse_dlna_duration_ms(&v),
                            "resolution" => resolution = parse_dlna_resolution(&v),
                            _ => {}
                        }
                    }

                    pending_res = Some(ResCandidate {
                        url: String::new(),
                        mime_type,
                        size_bytes,
                        duration_ms,
                        resolution,
                        is_transcoded,
                        is_thumbnail,
                    });
                }

                stack.push(local);
            }
            Ok(Event::Text(e)) => push_text(&mut current_text, e.into_inner()),
            Ok(Event::GeneralRef(e)) => push_entity(&mut current_text, &e.into_inner()),
            Ok(Event::CData(e)) => current_text.push_str(&e.into_inner()),
            Ok(Event::End(_)) => {
                let text = current_text.trim().to_string();
                current_text.clear();
                let tag = stack.pop().unwrap_or_default();

                match tag.as_str() {
                    "res" => {
                        if let Some(mut res) = pending_res.take() {
                            if !text.is_empty() {
                                res.url = text;
                                current_res_list.push(res);
                            }
                        }
                    }
                    "title" => {
                        if let Some(ref mut item) = current_item {
                            if item.title.is_empty() && !text.is_empty() {
                                item.title = text;
                            }
                        }
                    }
                    "class" => {
                        if let Some(ref mut item) = current_item {
                            if !text.is_empty() {
                                item.upnp_class = Some(text);
                            }
                        }
                    }
                    "albumarturi" => {
                        if let Some(ref mut item) = current_item {
                            if item.album_art_url.is_none() && !text.is_empty() {
                                item.album_art_url = Some(text);
                            }
                        }
                    }
                    "container" | "item" => {
                        if let Some(mut item) = current_item.take() {
                            if !current_res_list.is_empty() {
                                if item.album_art_url.is_none() {
                                    item.album_art_url = current_res_list
                                        .iter()
                                        .find(|r| {
                                            r.mime_type
                                                .as_deref()
                                                .is_some_and(|m| m.starts_with("image/"))
                                        })
                                        .map(|r| r.url.clone());
                                }
                                if let Some(best) =
                                    current_res_list.iter().max_by_key(|r| r.video_rank())
                                {
                                    item.stream_url = Some(best.url.clone());
                                    item.mime_type = best.mime_type.clone();
                                    item.size_bytes = best.size_bytes;
                                    item.duration_ms = best.duration_ms;
                                    item.resolution = best.resolution;
                                }
                            }
                            items.push(item);
                            current_res_list.clear();
                        }
                    }
                    _ => {}
                }
            }
            Ok(Event::Eof) => break,
            Err(err) => {
                return Err(FiraError::new(
                    ErrorCode::Decode,
                    format!("dlna: invalid DIDL-Lite XML: {err}"),
                ));
            }
            _ => {}
        }
    }

    Ok(items)
}

/// 解析 UPnP/DLNA 时长字符串（如 `1:23:45.678`、`00:24:10`、`2:05:30.50`）为毫秒。
pub fn parse_dlna_duration_ms(raw: &str) -> Option<u64> {
    let clean = raw.trim();
    if clean.is_empty() {
        return None;
    }
    let parts: Vec<&str> = clean.split(':').collect();
    if parts.len() < 3 {
        return None;
    }
    let hours: u64 = parts[0].trim().parse().ok()?;
    let minutes: u64 = parts[1].trim().parse().ok()?;
    let (secs, frac_ms) = if let Some((sec_str, frac_str)) = parts[2].trim().split_once('.') {
        let s: u64 = sec_str.parse().ok()?;
        let digits: String = frac_str
            .chars()
            .take_while(|c| c.is_ascii_digit())
            .collect();
        let ms = match digits.len() {
            0 => 0,
            1 => digits.parse::<u64>().ok()? * 100,
            2 => digits.parse::<u64>().ok()? * 10,
            _ => digits[..3].parse::<u64>().ok()?,
        };
        (s, ms)
    } else {
        let s: u64 = parts[2].trim().parse().ok()?;
        (s, 0)
    };

    let total_secs = hours
        .checked_mul(3600)?
        .checked_add(minutes.checked_mul(60)?)?
        .checked_add(secs)?;
    total_secs.checked_mul(1000)?.checked_add(frac_ms)
}

/// 解析 DLNA `resolution` 属性（如 `3840x2160`、`1920X1080`）为 `(width, height)`。
pub fn parse_dlna_resolution(raw: &str) -> Option<(u32, u32)> {
    let clean = raw.trim();
    let (w_str, h_str) = clean
        .split_once('x')
        .or_else(|| clean.split_once('X'))
        .or_else(|| clean.split_once('×'))?;
    let w: u32 = w_str.trim().parse().ok()?;
    let h: u32 = h_str.trim().parse().ok()?;
    (w > 0 && h > 0).then_some((w, h))
}

/// 从 `protocolInfo`（如 `http-get:*:video/x-matroska:DLNA.ORG_OP=01`）提取 MIME 类型。
pub fn extract_mime_from_protocol_info(protocol_info: &str) -> Option<String> {
    let mime = protocol_info.split(':').nth(2)?.trim();
    (!mime.is_empty() && mime != "*").then(|| mime.to_ascii_lowercase())
}

fn is_content_directory_service(service_type: &str) -> bool {
    let lower = service_type.trim().to_ascii_lowercase();
    lower.contains(":service:contentdirectory:")
}

fn local_name_lower(raw: &str) -> String {
    raw.rsplit_once(':')
        .map(|(_, local)| local)
        .unwrap_or(raw)
        .to_ascii_lowercase()
}

fn decode_attr_value(raw: &str) -> String {
    quick_xml::escape::unescape(raw)
        .map(|c| c.into_owned())
        .unwrap_or_else(|_| raw.to_string())
}

fn push_text(buf: &mut String, raw: std::borrow::Cow<'_, str>) {
    match quick_xml::escape::unescape(&raw) {
        Ok(decoded) => buf.push_str(&decoded),
        Err(_) => buf.push_str(&raw),
    }
}

fn push_entity(buf: &mut String, name: &str) {
    if let Some(resolved) = quick_xml::escape::resolve_xml_entity(name) {
        buf.push_str(resolved);
    } else if let Some(rest) = name.strip_prefix('#') {
        let code = if let Some(hex) = rest.strip_prefix(['x', 'X']) {
            u32::from_str_radix(hex, 16).ok()
        } else {
            rest.parse::<u32>().ok()
        };
        if let Some(ch) = code.and_then(char::from_u32) {
            buf.push(ch);
        }
    }
}

fn escape_xml_text(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for ch in input.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&apos;"),
            _ => out.push(ch),
        }
    }
    out
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::TcpListener;

    const SAMPLE_DESC_XML: &str = r#"<?xml version="1.0" encoding="utf-8"?>
    <root xmlns="urn:schemas-upnp-org:device-1-0">
      <device>
        <deviceType>urn:schemas-upnp-org:device:MediaServer:1</deviceType>
        <friendlyName>Synology NAS &amp; Cinema</friendlyName>
        <manufacturer>Synology Inc.</manufacturer>
        <modelName>DS920+</modelName>
        <UDN>uuid:11112222-3333-4444-5555-666677778888</UDN>
        <serviceList>
          <service>
            <serviceType>urn:schemas-upnp-org:service:ConnectionManager:1</serviceType>
            <controlURL>/upnp/control/ConnectionManager1</controlURL>
          </service>
          <service>
            <serviceType>urn:schemas-upnp-org:service:ContentDirectory:1</serviceType>
            <controlURL>/upnp/control/ContentDirectory1</controlURL>
          </service>
        </serviceList>
      </device>
    </root>"#;

    const SAMPLE_SOAP_BROWSE: &str = r#"<?xml version="1.0" encoding="utf-8"?>
    <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">
      <s:Body>
        <u:BrowseResponse xmlns:u="urn:schemas-upnp-org:service:ContentDirectory:1">
          <Result>&lt;DIDL-Lite xmlns=&quot;urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/&quot; xmlns:dc=&quot;http://purl.org/dc/elements/1.1/&quot; xmlns:upnp=&quot;urn:schemas-upnp-org:metadata-1-0/upnp/&quot;&gt;
            &lt;container id=&quot;1$4&quot; parentID=&quot;0&quot; childCount=&quot;42&quot;&gt;
              &lt;dc:title&gt;4K Movies&lt;/dc:title&gt;
              &lt;upnp:class&gt;object.container.storageFolder&lt;/upnp:class&gt;
            &lt;/container&gt;
            &lt;item id=&quot;1$4$99&quot; parentID=&quot;1$4&quot;&gt;
              &lt;dc:title&gt;Dune &amp;amp; Part One&lt;/dc:title&gt;
              &lt;upnp:class&gt;object.item.videoItem.movie&lt;/upnp:class&gt;
              &lt;upnp:albumArtURI&gt;http://192.168.1.10:50001/art/99.jpg&lt;/upnp:albumArtURI&gt;
              &lt;res protocolInfo=&quot;http-get:*:image/jpeg:DLNA.ORG_PN=JPEG_TN&quot; resolution=&quot;160x240&quot;&gt;http://192.168.1.10:50001/thumb/99.jpg&lt;/res&gt;
              &lt;res protocolInfo=&quot;http-get:*:video/mp4:DLNA.ORG_CI=1&quot; size=&quot;4000000000&quot; duration=&quot;2:35:10.500&quot; resolution=&quot;1920x1080&quot;&gt;http://192.168.1.10:50001/transcode/99.mp4&lt;/res&gt;
              &lt;res protocolInfo=&quot;http-get:*:video/x-matroska:DLNA.ORG_OP=01;DLNA.ORG_CI=0&quot; size=&quot;32000000000&quot; duration=&quot;2:35:10.500&quot; resolution=&quot;3840x2160&quot;&gt;http://192.168.1.10:50001/media/99.mkv&lt;/res&gt;
            &lt;/item&gt;
          &lt;/DIDL-Lite&gt;</Result>
          <NumberReturned>2</NumberReturned>
          <TotalMatches>2</TotalMatches>
          <UpdateID>7</UpdateID>
        </u:BrowseResponse>
      </s:Body>
    </s:Envelope>"#;

    #[test]
    fn parses_device_description_and_resolves_relative_control_url() {
        let server = parse_device_description_xml(
            "http://192.168.1.10:50001/desc/device.xml",
            SAMPLE_DESC_XML,
        )
        .expect("parse desc");

        assert_eq!(server.udn, "uuid:11112222-3333-4444-5555-666677778888");
        assert_eq!(server.friendly_name, "Synology NAS & Cinema");
        assert_eq!(server.manufacturer.as_deref(), Some("Synology Inc."));
        assert_eq!(server.model_name.as_deref(), Some("DS920+"));
        assert_eq!(
            server.content_directory_control_url,
            "http://192.168.1.10:50001/upnp/control/ContentDirectory1"
        );
    }

    #[test]
    fn parses_soap_escaped_didl_lite_and_selects_best_4k_video_res() {
        let page = extract_browse_response(SAMPLE_SOAP_BROWSE).expect("parse soap");
        assert_eq!(page.number_returned, 2);
        assert_eq!(page.total_matches, 2);
        assert_eq!(page.update_id.as_deref(), Some("7"));
        assert_eq!(page.items.len(), 2);

        let folder = &page.items[0];
        assert!(folder.is_container);
        assert_eq!(folder.object_id, "1$4");
        assert_eq!(folder.parent_id, "0");
        assert_eq!(folder.title, "4K Movies");
        assert_eq!(folder.child_count, Some(42));

        let movie = &page.items[1];
        assert!(!movie.is_container);
        assert_eq!(movie.object_id, "1$4$99");
        assert_eq!(movie.title, "Dune & Part One");
        assert_eq!(
            movie.stream_url.as_deref(),
            Some("http://192.168.1.10:50001/media/99.mkv")
        );
        assert_eq!(movie.mime_type.as_deref(), Some("video/x-matroska"));
        assert_eq!(movie.size_bytes, Some(32_000_000_000));
        assert_eq!(movie.duration_ms, Some(9_310_500));
        assert_eq!(movie.resolution, Some((3840, 2160)));
        assert_eq!(
            movie.album_art_url.as_deref(),
            Some("http://192.168.1.10:50001/art/99.jpg")
        );
    }

    #[test]
    fn parses_duration_resolution_and_protocol_info_variants() {
        assert_eq!(parse_dlna_duration_ms("0:01:30"), Some(90_000));
        assert_eq!(parse_dlna_duration_ms("02:35:10.5"), Some(9_310_500));
        assert_eq!(parse_dlna_duration_ms("01:00:00.025"), Some(3_600_025));
        assert_eq!(parse_dlna_duration_ms("invalid"), None);

        assert_eq!(parse_dlna_resolution("3840x2160"), Some((3840, 2160)));
        assert_eq!(parse_dlna_resolution("1920X1080"), Some((1920, 1080)));
        assert_eq!(parse_dlna_resolution("0x1080"), None);

        assert_eq!(
            extract_mime_from_protocol_info("http-get:*:video/mp4:*"),
            Some("video/mp4".into())
        );
        assert_eq!(extract_mime_from_protocol_info("http-get:*:*:*"), None);
    }

    #[test]
    fn soap_envelope_escapes_special_object_id() {
        let env = build_browse_soap_envelope("0$Movies&<1>", 10, 50);
        assert!(env.contains("<ObjectID>0$Movies&amp;&lt;1&gt;</ObjectID>"));
        assert!(env.contains("<StartingIndex>10</StartingIndex>"));
        assert!(env.contains("<RequestedCount>50</RequestedCount>"));
    }

    #[tokio::test]
    async fn mock_http_dlna_server_discovery_and_browse() {
        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let addr = listener.local_addr().expect("local addr");

        let server_task = tokio::spawn(async move {
            for _ in 0..2 {
                let (mut sock, _) = listener.accept().await.expect("accept");
                let mut buf = vec![0u8; 4096];
                let n = sock.read(&mut buf).await.expect("read");
                let req = String::from_utf8_lossy(&buf[..n]);
                let body = if req.starts_with("GET /desc.xml") {
                    SAMPLE_DESC_XML
                } else {
                    SAMPLE_SOAP_BROWSE
                };
                let resp = format!(
                    "HTTP/1.1 200 OK\r\nContent-Type: text/xml; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                    body.len(),
                    body
                );
                sock.write_all(resp.as_bytes()).await.expect("write");
            }
        });

        let client = DlnaBrowserClient::new().expect("client");
        let server = client
            .fetch_device_description(&format!("http://{addr}/desc.xml"))
            .await
            .expect("fetch desc");
        assert_eq!(
            server.content_directory_control_url,
            format!("http://{addr}/upnp/control/ContentDirectory1")
        );

        let page = client
            .browse_children(&server.content_directory_control_url, "0", 0, 100)
            .await
            .expect("browse");
        assert_eq!(page.items.len(), 2);
        assert_eq!(page.items[1].resolution, Some((3840, 2160)));

        server_task.await.expect("server task");
    }
}
