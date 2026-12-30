use anyhow::{Context, Result};
use base64::Engine;
use serde_json::Value;
use std::io::Write;
use std::path::Path;
use zip::write::SimpleFileOptions;

const NS: &str = "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\"";
const REL: &str = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
const TYPE: &str = "application/vnd.openxmlformats-officedocument.presentationml";
const HEAD: &str = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n";
const GROUP: &str = "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"0\" cy=\"0\"/><a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"0\" cy=\"0\"/></a:xfrm></p:grpSpPr>";
const MAP: &str = "<p:clrMap bg1=\"lt1\" tx1=\"dk1\" bg2=\"lt2\" tx2=\"dk2\" accent1=\"accent1\" accent2=\"accent2\" accent3=\"accent3\" accent4=\"accent4\" accent5=\"accent5\" accent6=\"accent6\" hlink=\"hlink\" folHlink=\"folHlink\"/>";

fn escape(text: &str) -> String {
    text.chars()
        .filter(|c| !c.is_control() || matches!(c, '\n' | '\t'))
        .collect::<String>()
        .replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
}

fn emu(pixels: f64) -> i64 {
    (pixels * 9525.0).round() as i64
}

fn frame(part: &Value) -> String {
    let get = |key: &str| part[key].as_f64().unwrap_or_default();
    format!(
        "<a:xfrm><a:off x=\"{}\" y=\"{}\"/><a:ext cx=\"{}\" cy=\"{}\"/></a:xfrm>",
        emu(get("x")),
        emu(get("y")),
        emu(get("width")).max(1),
        emu(get("height")).max(1)
    )
}

fn color(part: &Value, rgb: &str, alpha: &str) -> String {
    let hex = part[rgb]
        .as_str()
        .filter(|h| h.len() == 6 && h.chars().all(|c| c.is_ascii_hexdigit()))
        .unwrap_or("000000")
        .to_ascii_uppercase();
    let alpha = part[alpha].as_f64().unwrap_or(1.0).clamp(0.0, 1.0);
    if alpha < 0.005 {
        return "<a:noFill/>".to_string();
    }
    let alpha = if alpha > 0.995 {
        String::new()
    } else {
        format!("<a:alpha val=\"{}\"/>", (alpha * 100_000.0) as i64)
    };
    format!("<a:solidFill><a:srgbClr val=\"{hex}\">{alpha}</a:srgbClr></a:solidFill>")
}

fn font(name: &str) -> &str {
    match name {
        "" | "system-ui" | "-apple-system" | "BlinkMacSystemFont" | "sans-serif"
        | "ui-sans-serif" | "ui-rounded" => "Arial",
        "ui-serif" | "serif" => "Georgia",
        "ui-monospace" | "monospace" | "Menlo" | "SF Mono" => "Courier New",
        other => other,
    }
}

fn run(run: &Value) -> String {
    let get = |key: &str| run[key].as_f64().unwrap_or_default();
    let on = |key: &str| u8::from(run[key].as_bool().unwrap_or(false));
    let spacing = (get("spacing") * 75.0).round() as i64;
    let face = escape(font(run["font"].as_str().unwrap_or_default()));
    let look = format!(
        "sz=\"{}\" b=\"{}\" i=\"{}\"{} dirty=\"0\">{}<a:latin typeface=\"{face}\"/><a:ea typeface=\"{face}\"/><a:cs typeface=\"{face}\"/>",
        ((get("size") * 75.0).round() as i64).clamp(100, 400_000),
        on("bold"),
        on("italic"),
        if spacing == 0 {
            String::new()
        } else {
            format!(" spc=\"{spacing}\"")
        },
        color(run, "color", "alpha"),
    );
    if run["break"] == true {
        return "<a:br/>".to_string();
    }
    format!(
        "<a:r><a:rPr lang=\"en-US\" {look}</a:rPr><a:t>{}</a:t></a:r>",
        escape(run["text"].as_str().unwrap_or_default())
    )
}

fn shape(part: &Value, id: usize) -> Option<(String, Option<Vec<u8>>)> {
    let get = |key: &str| part[key].as_f64().unwrap_or_default();
    match part["kind"].as_str()? {
        "shape" => {
            let radius = get("radius");
            let form = if radius < 0.5 {
                "<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom>".to_string()
            } else {
                let part = radius / get("width").min(get("height")).max(1.0);
                format!(
                    "<a:prstGeom prst=\"roundRect\"><a:avLst><a:gd name=\"adj\" fmla=\"val {}\"/></a:avLst></a:prstGeom>",
                    (part * 100_000.0).min(50_000.0) as i64
                )
            };
            let line = if get("line") > 0.0 {
                format!(
                    "<a:ln w=\"{}\">{}</a:ln>",
                    emu(get("line")),
                    color(part, "lineColor", "lineAlpha")
                )
            } else {
                "<a:ln><a:noFill/></a:ln>".to_string()
            };
            Some((
                format!(
                    "<p:sp><p:nvSpPr><p:cNvPr id=\"{id}\" name=\"Shape {id}\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr>{}{form}{}{line}</p:spPr></p:sp>",
                    frame(part),
                    color(part, "fill", "fillAlpha")
                ),
                None,
            ))
        }
        "text" => {
            let runs = part["runs"].as_array()?;
            let size = runs
                .iter()
                .filter_map(|r| r["size"].as_f64())
                .fold(0.0, f64::max);
            let single = part["rows"].as_u64().unwrap_or(1) <= 1;
            let align = match part["align"].as_str().unwrap_or_default() {
                "center" => "ctr",
                "right" | "end" => "r",
                _ => "l",
            };
            let leading = (part["line"].as_f64().unwrap_or(1.2) * size * 75.0).round() as i64;
            let mut place = part.clone();
            let extra = if single {
                get("width") * 0.06 + 8.0
            } else {
                get("width") * 0.02 + 2.0
            };
            let shift = match align {
                "ctr" if single => extra / 2.0,
                "r" => extra,
                _ => 0.0,
            };
            place["x"] = Value::from(get("x") - shift);
            place["width"] = Value::from(get("width") + extra);
            Some((
                format!(
                    "<p:sp><p:nvSpPr><p:cNvPr id=\"{id}\" name=\"Text {id}\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr><p:spPr>{}<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom><a:noFill/></p:spPr><p:txBody><a:bodyPr wrap=\"{}\" lIns=\"0\" tIns=\"0\" rIns=\"0\" bIns=\"0\" anchor=\"t\"><a:noAutofit/></a:bodyPr><a:lstStyle/><a:p><a:pPr algn=\"{align}\"><a:lnSpc><a:spcPts val=\"{}\"/></a:lnSpc><a:spcBef><a:spcPts val=\"0\"/></a:spcBef><a:buNone/></a:pPr>{}</a:p></p:txBody></p:sp>",
                    frame(&place),
                    if single { "none" } else { "square" },
                    leading.clamp(100, 158_400),
                    runs.iter().map(run).collect::<String>()
                ),
                None,
            ))
        }
        "picture" => {
            let bytes = base64::engine::general_purpose::STANDARD
                .decode(part["data"].as_str()?)
                .ok()?;
            Some((
                format!(
                    "<p:pic><p:nvPicPr><p:cNvPr id=\"{id}\" name=\"Picture {id}\"/><p:cNvPicPr><a:picLocks noChangeAspect=\"1\"/></p:cNvPicPr><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed=\"PICTURE\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr>{}<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:pic>",
                    frame(part)
                ),
                Some(bytes),
            ))
        }
        _ => None,
    }
}

fn relations(items: &[(String, &str, String)]) -> String {
    let list: String = items
        .iter()
        .map(|(id, kind, target)| {
            format!("<Relationship Id=\"{id}\" Type=\"{REL}/{kind}\" Target=\"{target}\"/>")
        })
        .collect();
    format!(
        "{HEAD}<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">{list}</Relationships>"
    )
}

fn theme() -> String {
    let colors: String = [
        ("dk1", "000000"),
        ("lt1", "FFFFFF"),
        ("dk2", "333333"),
        ("lt2", "EEEEEE"),
        ("accent1", "3A6FD8"),
        ("accent2", "D9693F"),
        ("accent3", "2A9D7C"),
        ("accent4", "C9940F"),
        ("accent5", "7A5BD0"),
        ("accent6", "C94F86"),
        ("hlink", "3A6FD8"),
        ("folHlink", "7A5BD0"),
    ]
    .iter()
    .map(|(name, hex)| format!("<a:{name}><a:srgbClr val=\"{hex}\"/></a:{name}>"))
    .collect();
    let face = "<a:latin typeface=\"Arial\"/><a:ea typeface=\"\"/><a:cs typeface=\"\"/>";
    let fill = "<a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill>".repeat(3);
    let line =
        "<a:ln w=\"9525\"><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill></a:ln>".repeat(3);
    let effect = "<a:effectStyle><a:effectLst/></a:effectStyle>".repeat(3);
    format!(
        "{HEAD}<a:theme xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" name=\"bax\"><a:themeElements><a:clrScheme name=\"bax\">{colors}</a:clrScheme><a:fontScheme name=\"bax\"><a:majorFont>{face}</a:majorFont><a:minorFont>{face}</a:minorFont></a:fontScheme><a:fmtScheme name=\"bax\"><a:fillStyleLst>{fill}</a:fillStyleLst><a:lnStyleLst>{line}</a:lnStyleLst><a:effectStyleLst>{effect}</a:effectStyleLst><a:bgFillStyleLst>{fill}</a:bgFillStyleLst></a:fmtScheme></a:themeElements></a:theme>"
    )
}

fn note(text: &str) -> String {
    let lines: String = text
        .lines()
        .map(|l| {
            format!(
                "<a:p><a:r><a:rPr lang=\"en-US\"/><a:t>{}</a:t></a:r></a:p>",
                escape(l)
            )
        })
        .collect();
    format!(
        "{HEAD}<p:notes {NS}><p:cSld><p:spTree>{GROUP}<p:sp><p:nvSpPr><p:cNvPr id=\"2\" name=\"Slide\"/><p:cNvSpPr><a:spLocks noGrp=\"1\" noRot=\"1\" noChangeAspect=\"1\"/></p:cNvSpPr><p:nvPr><p:ph type=\"sldImg\"/></p:nvPr></p:nvSpPr><p:spPr/></p:sp><p:sp><p:nvSpPr><p:cNvPr id=\"3\" name=\"Notes\"/><p:cNvSpPr><a:spLocks noGrp=\"1\"/></p:cNvSpPr><p:nvPr><p:ph type=\"body\" idx=\"1\"/></p:nvPr></p:nvSpPr><p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/>{lines}</p:txBody></p:sp></p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:notes>"
    )
}

fn notes_master() -> String {
    format!(
        "{HEAD}<p:notesMaster {NS}><p:cSld><p:bg><p:bgRef idx=\"1001\"><a:schemeClr val=\"bg1\"/></p:bgRef></p:bg><p:spTree>{GROUP}<p:sp><p:nvSpPr><p:cNvPr id=\"2\" name=\"Slide\"/><p:cNvSpPr><a:spLocks noGrp=\"1\" noRot=\"1\" noChangeAspect=\"1\"/></p:cNvSpPr><p:nvPr><p:ph type=\"sldImg\" idx=\"2\"/></p:nvPr></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"685800\" y=\"1143000\"/><a:ext cx=\"5486400\" cy=\"3086100\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:sp><p:sp><p:nvSpPr><p:cNvPr id=\"3\" name=\"Notes\"/><p:cNvSpPr><a:spLocks noGrp=\"1\"/></p:cNvSpPr><p:nvPr><p:ph type=\"body\" idx=\"1\"/></p:nvPr></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"685800\" y=\"4400550\"/><a:ext cx=\"5486400\" cy=\"3600450\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:endParaRPr lang=\"en-US\"/></a:p></p:txBody></p:sp></p:spTree></p:cSld>{MAP}</p:notesMaster>"
    )
}

pub fn build(title: &str, slides: &[Value]) -> Result<Vec<u8>> {
    let mut files: Vec<(String, Vec<u8>)> = Vec::new();
    let mut kinds = String::new();
    let mut kind = |path: &str, name: &str| {
        kinds.push_str(&format!(
            "<Override PartName=\"/{path}\" ContentType=\"{name}\"/>"
        ));
    };
    let mut deck = vec![
        (
            "rId1".to_string(),
            "slideMaster",
            "slideMasters/slideMaster1.xml".to_string(),
        ),
        (
            "rId2".to_string(),
            "notesMaster",
            "notesMasters/notesMaster1.xml".to_string(),
        ),
        ("rId3".to_string(), "theme", "theme/theme1.xml".to_string()),
    ];
    let mut list = String::new();
    let mut pictures = 0;
    for (at, slide) in slides.iter().enumerate() {
        let number = at + 1;
        let mut links = vec![(
            "rId1".to_string(),
            "slideLayout",
            "../slideLayouts/slideLayout1.xml".to_string(),
        )];
        let mut body = String::new();
        for (index, part) in slide["parts"].as_array().into_iter().flatten().enumerate() {
            let Some((mut xml, picture)) = shape(part, index + 2) else {
                continue;
            };
            if let Some(bytes) = picture {
                pictures += 1;
                let id = format!("rId{}", links.len() + 1);
                xml = xml.replace("PICTURE", &id);
                links.push((id, "image", format!("../media/image{pictures}.png")));
                files.push((format!("ppt/media/image{pictures}.png"), bytes));
            }
            body.push_str(&xml);
        }
        let notes = slide["notes"].as_str().unwrap_or_default();
        if !notes.is_empty() {
            let path = format!("ppt/notesSlides/notesSlide{number}.xml");
            kind(&path, &format!("{TYPE}.notesSlide+xml"));
            files.push((path, note(notes).into_bytes()));
            files.push((
                format!("ppt/notesSlides/_rels/notesSlide{number}.xml.rels"),
                relations(&[
                    (
                        "rId1".into(),
                        "notesMaster",
                        "../notesMasters/notesMaster1.xml".into(),
                    ),
                    (
                        "rId2".into(),
                        "slide",
                        format!("../slides/slide{number}.xml"),
                    ),
                ])
                .into_bytes(),
            ));
            links.push((
                format!("rId{}", links.len() + 1),
                "notesSlide",
                format!("../notesSlides/notesSlide{number}.xml"),
            ));
        }
        let path = format!("ppt/slides/slide{number}.xml");
        kind(&path, &format!("{TYPE}.slide+xml"));
        files.push((
            path,
            format!(
                "{HEAD}<p:sld {NS}><p:cSld name=\"{}\"><p:bg><p:bgPr>{}<a:effectLst/></p:bgPr></p:bg><p:spTree>{GROUP}{body}</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>",
                escape(slide["name"].as_str().unwrap_or_default()),
                color(slide, "background", "none")
            )
            .into_bytes(),
        ));
        files.push((
            format!("ppt/slides/_rels/slide{number}.xml.rels"),
            relations(&links).into_bytes(),
        ));
        let id = format!("rId{}", deck.len() + 1);
        list.push_str(&format!("<p:sldId id=\"{}\" r:id=\"{id}\"/>", 256 + at));
        deck.push((id, "slide", format!("slides/slide{number}.xml")));
    }
    let empty = format!("<p:cSld><p:spTree>{GROUP}</p:spTree></p:cSld>");
    let fixed = [
        (
            "ppt/presentation.xml",
            format!("{TYPE}.presentation.main+xml"),
            format!(
                "{HEAD}<p:presentation {NS}><p:sldMasterIdLst><p:sldMasterId id=\"2147483648\" r:id=\"rId1\"/></p:sldMasterIdLst><p:notesMasterIdLst><p:notesMasterId r:id=\"rId2\"/></p:notesMasterIdLst><p:sldIdLst>{list}</p:sldIdLst><p:sldSz cx=\"12192000\" cy=\"6858000\"/><p:notesSz cx=\"6858000\" cy=\"9144000\"/></p:presentation>"
            ),
        ),
        (
            "ppt/slideMasters/slideMaster1.xml",
            format!("{TYPE}.slideMaster+xml"),
            format!(
                "{HEAD}<p:sldMaster {NS}><p:cSld><p:bg><p:bgRef idx=\"1001\"><a:schemeClr val=\"bg1\"/></p:bgRef></p:bg><p:spTree>{GROUP}</p:spTree></p:cSld>{MAP}<p:sldLayoutIdLst><p:sldLayoutId id=\"2147483649\" r:id=\"rId1\"/></p:sldLayoutIdLst><p:txStyles><p:titleStyle/><p:bodyStyle/><p:otherStyle/></p:txStyles></p:sldMaster>"
            ),
        ),
        (
            "ppt/slideLayouts/slideLayout1.xml",
            format!("{TYPE}.slideLayout+xml"),
            format!(
                "{HEAD}<p:sldLayout {NS} type=\"blank\" preserve=\"1\">{empty}<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>"
            ),
        ),
        (
            "ppt/notesMasters/notesMaster1.xml",
            format!("{TYPE}.notesMaster+xml"),
            notes_master(),
        ),
        (
            "ppt/theme/theme1.xml",
            "application/vnd.openxmlformats-officedocument.theme+xml".to_string(),
            theme(),
        ),
        (
            "ppt/theme/theme2.xml",
            "application/vnd.openxmlformats-officedocument.theme+xml".to_string(),
            theme(),
        ),
        (
            "docProps/core.xml",
            "application/vnd.openxmlformats-package.core-properties+xml".to_string(),
            format!(
                "{HEAD}<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:title>{}</dc:title></cp:coreProperties>",
                escape(title)
            ),
        ),
    ];
    for (path, name, content) in fixed {
        kind(path, &name);
        files.push((path.to_string(), content.into_bytes()));
    }
    let layout = [(
        "rId1".to_string(),
        "slideMaster",
        "../slideMasters/slideMaster1.xml".to_string(),
    )];
    let master = [
        (
            "rId1".to_string(),
            "slideLayout",
            "../slideLayouts/slideLayout1.xml".to_string(),
        ),
        (
            "rId2".to_string(),
            "theme",
            "../theme/theme1.xml".to_string(),
        ),
    ];
    let notes = [(
        "rId1".to_string(),
        "theme",
        "../theme/theme2.xml".to_string(),
    )];
    files.push((
        "ppt/_rels/presentation.xml.rels".into(),
        relations(&deck).into_bytes(),
    ));
    files.push((
        "ppt/slideLayouts/_rels/slideLayout1.xml.rels".into(),
        relations(&layout).into_bytes(),
    ));
    files.push((
        "ppt/slideMasters/_rels/slideMaster1.xml.rels".into(),
        relations(&master).into_bytes(),
    ));
    files.push((
        "ppt/notesMasters/_rels/notesMaster1.xml.rels".into(),
        relations(&notes).into_bytes(),
    ));
    let root = format!(
        "{HEAD}<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"{REL}/officeDocument\" Target=\"ppt/presentation.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties\" Target=\"docProps/core.xml\"/></Relationships>"
    );
    let types = format!(
        "{HEAD}<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Default Extension=\"png\" ContentType=\"image/png\"/>{kinds}</Types>"
    );
    let mut out = zip::ZipWriter::new(std::io::Cursor::new(Vec::new()));
    let options = SimpleFileOptions::default();
    for (path, bytes) in [
        ("[Content_Types].xml".to_string(), types.into_bytes()),
        ("_rels/.rels".to_string(), root.into_bytes()),
    ]
    .into_iter()
    .chain(files)
    {
        out.start_file(path, options)?;
        out.write_all(&bytes)?;
    }
    Ok(out.finish()?.into_inner())
}

pub fn save(title: &str, slides: &Value, path: &Path) -> Result<()> {
    let slides = slides.as_array().context("missing slides")?;
    std::fs::write(path, build(title, slides)?)
        .with_context(|| format!("could not write {}", path.display()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use std::io::Read;

    #[test]
    fn a_deck_has_every_part_it_points_to() {
        let slides = [
            json!({"name": "A & B", "background": "1f6b4a", "notes": "Say <hi>", "parts": [
                {"kind": "shape", "x": 1, "y": 2, "width": 100, "height": 50, "fill": "ffffff", "fillAlpha": 0.5, "radius": 50, "line": 2, "lineColor": "000000", "lineAlpha": 1},
                {"kind": "text", "x": 1, "y": 2, "width": 100, "height": 50, "rows": 1, "line": 1.2, "align": "center", "runs": [{"text": "1 < 2", "size": 28, "bold": true, "color": "17221c", "alpha": 1, "font": "system-ui"}]},
                {"kind": "picture", "x": 0, "y": 0, "width": 10, "height": 10, "data": "AAAA"},
            ]}),
            json!({"name": "", "background": "ffffff", "parts": []}),
        ];
        let bytes = build("Deck", &slides).unwrap();
        let mut zip = zip::ZipArchive::new(std::io::Cursor::new(bytes)).unwrap();
        let names: Vec<String> = (0..zip.len())
            .map(|at| zip.by_index(at).unwrap().name().unwrap().to_string())
            .collect();
        let mut read = |name: &str| {
            let mut text = String::new();
            zip.by_name(name)
                .unwrap()
                .read_to_string(&mut text)
                .unwrap();
            text
        };
        let slide = read("ppt/slides/slide1.xml");
        assert!(slide.contains("1 &lt; 2") && slide.contains("r:embed=\"rId2\""));
        assert!(slide.contains("sz=\"2100\"") && slide.contains("<a:alpha val=\"50000\"/>"));
        assert!(read("ppt/notesSlides/notesSlide1.xml").contains("Say &lt;hi&gt;"));
        let types = read("[Content_Types].xml");
        for part in types.split("PartName=\"/").skip(1) {
            let part = part.split('"').next().unwrap();
            assert!(names.iter().any(|n| n == part), "{part}");
        }
    }
}
