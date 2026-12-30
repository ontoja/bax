use crate::config::{Config, McpConfig};
use serde_json::Value;
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

pub const ID: &str = "roblox-studio";
pub const TITLE: &str = "Roblox Studio";
pub const LIST: &str = "list_roblox_studios";
const PROGRAM: &str = "RobloxStudio.app/Contents/MacOS/StudioMCP";

fn installed() -> Option<PathBuf> {
    let own = dirs::home_dir().map(|home| home.join("Applications"));
    [Some(PathBuf::from("/Applications")), own]
        .into_iter()
        .flatten()
        .map(|folder| folder.join(PROGRAM))
        .find(|path| path.is_file())
}

pub fn servers(cfg: &Config) -> BTreeMap<String, McpConfig> {
    with(cfg.mcp.clone(), installed().as_deref())
}

pub fn is_auto(name: &str, server: &McpConfig) -> bool {
    name == ID && runs_studio(server)
}

pub fn switch(cfg: &mut Config, name: &str, on: bool) -> bool {
    let Some(mut server) = servers(cfg).remove(name).filter(|s| is_auto(name, s)) else {
        return false;
    };
    if on {
        cfg.mcp.remove(name);
    } else {
        server.disabled = true;
        cfg.mcp.insert(name.to_string(), server);
    }
    true
}

pub fn open_places(answer: &str) -> Vec<String> {
    let value: Value = serde_json::from_str(answer).unwrap_or_default();
    let list = value["studios"].as_array().cloned().unwrap_or_default();
    list.iter()
        .map(|studio| {
            ["name", "place_name", "placeName", "title"]
                .iter()
                .find_map(|key| studio[*key].as_str())
                .filter(|name| !name.trim().is_empty())
                .unwrap_or(TITLE)
                .to_string()
        })
        .collect()
}

fn runs_studio(server: &McpConfig) -> bool {
    let program = server.command.as_deref().unwrap_or_default();
    Path::new(program).ends_with(PROGRAM)
}

fn with(
    mut servers: BTreeMap<String, McpConfig>,
    program: Option<&Path>,
) -> BTreeMap<String, McpConfig> {
    let Some(program) = program else {
        return servers;
    };
    if !servers.contains_key(ID) && !servers.values().any(runs_studio) {
        let server = McpConfig {
            command: Some(program.display().to_string()),
            ..McpConfig::default()
        };
        servers.insert(ID.to_string(), server);
    }
    servers
}

#[cfg(test)]
mod tests {
    use super::*;

    fn program() -> PathBuf {
        Path::new("/Applications").join(PROGRAM)
    }

    #[test]
    fn studio_joins_only_when_installed() {
        assert!(with(BTreeMap::new(), None).is_empty());
        let servers = with(BTreeMap::new(), Some(&program()));
        assert!(is_auto(ID, &servers[ID]) && !servers[ID].disabled);
    }

    #[test]
    fn a_server_the_user_set_up_is_not_doubled() {
        let own = with(BTreeMap::new(), Some(&program())).remove(ID).unwrap();
        let mine = BTreeMap::from([("my-roblox".to_string(), own)]);
        assert_eq!(with(mine.clone(), Some(&program())), mine);
    }

    #[test]
    fn switched_off_studio_stays_off() {
        let mut off = with(BTreeMap::new(), Some(&program()));
        off.get_mut(ID).unwrap().disabled = true;
        let mut cfg = Config {
            mcp: off,
            ..Config::default()
        };
        assert!(with(cfg.mcp.clone(), Some(&program()))[ID].disabled);
        assert!(switch(&mut cfg, ID, true));
        assert!(cfg.mcp.is_empty());
        assert!(!switch(&mut cfg, "gmail", false));
    }

    #[test]
    fn open_places_are_read_from_the_answer() {
        assert!(open_places(r#"{"studios":[]}"#).is_empty());
        assert!(open_places("not json").is_empty());
        let two = r#"{"studios":[{"id":"1","name":"Obby"},{"id":"2"}]}"#;
        assert_eq!(open_places(two), ["Obby", TITLE]);
    }
}
