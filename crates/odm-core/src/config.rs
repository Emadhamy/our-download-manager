//! Application configuration loading and saving.
//! Reads/writes from a TOML file in the config directory.

use std::fs;
use std::path::{Path, PathBuf};

use crate::models::AppConfig;

/// Path to the configuration file (platform-appropriate).
pub fn config_path() -> PathBuf {
    if let Some(dir) = dirs::config_dir() {
        dir.join("our-download-manager").join("config.toml")
    } else {
        PathBuf::from("config.toml")
    }
}

/// Load configuration from disk, or return defaults if not found.
pub fn load_config() -> AppConfig {
    load_config_from(&config_path())
}

/// Load configuration from an explicit file (defaults when missing/broken).
pub fn load_config_from(path: &Path) -> AppConfig {
    if !path.exists() {
        return AppConfig::default();
    }
    match fs::read_to_string(path) {
        Ok(content) => toml::from_str(&content).unwrap_or_default(),
        Err(_) => AppConfig::default(),
    }
}

/// Save configuration to the platform default path.
pub fn save_config(config: &AppConfig) -> Result<(), String> {
    save_config_to(&config_path(), config)
}

/// Save configuration to an explicit file (e.g. the app-private dir on
/// Android, where `dirs::config_dir()` does not exist).
pub fn save_config_to(path: &Path, config: &AppConfig) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    let content = toml::to_string_pretty(config).map_err(|e| e.to_string())?;
    fs::write(path, content).map_err(|e| e.to_string())?;
    Ok(())
}

/// Validate configuration values.
pub fn validate_config(config: &AppConfig) -> Result<(), String> {
    if config.max_concurrent_downloads == 0 {
        return Err("max_concurrent_downloads must be > 0".to_string());
    }
    if config.default_max_connections == 0 {
        return Err("default_max_connections must be > 0".to_string());
    }
    if config.save_interval_secs == 0 {
        return Err("save_interval_secs must be > 0".to_string());
    }
    match config.accent_color.as_str() {
        "blue" | "cyan" | "violet" | "green" | "orange" | "rose" | "graphite" => {}
        other => return Err(format!("unknown accent_color {other:?}")),
    }
    match config.number_format.as_str() {
        "western" | "arabic" => {}
        other => return Err(format!("unknown number_format {other:?}")),
    }
    match config.wallpaper.as_str() {
        "aurora" | "waves" | "stars" | "image" => {}
        other => return Err(format!("unknown wallpaper {other:?}")),
    }
    match config.video_quality.as_str() {
        "best" | "1080" | "720" | "480" | "audio" => {}
        other => return Err(format!("unknown video_quality {other:?}")),
    }
    match config.video_audio_format.as_str() {
        "mp3" | "m4a" | "opus" | "flac" => {}
        other => return Err(format!("unknown video_audio_format {other:?}")),
    }
    if let Some(proxy) = &config.proxy_url {
        let proxy = proxy.trim();
        if !proxy.is_empty() {
            let url =
                url::Url::parse(proxy).map_err(|e| format!("invalid proxy URL: {e}"))?;
            match url.scheme() {
                "http" | "https" | "socks4" | "socks5" | "socks5h" => {}
                other => {
                    return Err(format!(
                        "proxy scheme must be http/https/socks4/socks5, got {other:?}"
                    ))
                }
            }
            if url.host_str().is_none() {
                return Err("proxy URL must include a host".to_string());
            }
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::models::CustomCategory;

    #[test]
    fn default_config_is_valid() {
        let config = AppConfig::default();
        assert!(validate_config(&config).is_ok());
    }

    #[test]
    fn validate_rejects_zero_values() {
        let mut config = AppConfig {
            max_concurrent_downloads: 0,
            ..Default::default()
        };
        assert!(validate_config(&config).is_err());
        config.max_concurrent_downloads = 1;

        config.default_max_connections = 0;
        assert!(validate_config(&config).is_err());
        config.default_max_connections = 1;

        config.save_interval_secs = 0;
        assert!(validate_config(&config).is_err());
    }

    #[test]
    fn config_round_trips_through_toml() {
        let config = AppConfig {
            default_download_folder: PathBuf::from("/tmp/downloads"),
            max_concurrent_downloads: 3,
            default_max_connections: 12,
            default_speed_limit: Some(2_000_000),
            enable_http3: false,
            language: "ar".to_string(),
            theme: "dark".to_string(),
            custom_categories: vec![CustomCategory {
                id: 1,
                name: "Podcasts".to_string(),
                file_types: "MP3 M4A".to_string(),
                sites: "example.com".to_string(),
                folder: Some(PathBuf::from("/tmp/podcasts")),
            }],
            ..Default::default()
        };

        let encoded = toml::to_string_pretty(&config).expect("serialize config");
        let decoded: AppConfig = toml::from_str(&encoded).expect("deserialize config");

        assert_eq!(decoded.default_download_folder, config.default_download_folder);
        assert_eq!(decoded.max_concurrent_downloads, 3);
        assert_eq!(decoded.default_max_connections, 12);
        assert_eq!(decoded.default_speed_limit, Some(2_000_000));
        assert!(!decoded.enable_http3);
        assert!(decoded.enable_http2);
        assert_eq!(decoded.language, "ar");
        assert_eq!(decoded.theme, "dark");
        assert_eq!(decoded.custom_categories.len(), 1);
        assert_eq!(decoded.custom_categories[0].name, "Podcasts");
        assert!(validate_config(&decoded).is_ok());
    }

    #[test]
    fn old_config_files_without_new_keys_still_load() {
        let toml_str = r#"
default_download_folder = "/tmp/downloads"
max_concurrent_downloads = 4
default_max_connections = 16
enable_http3 = false
language = "ar"
theme = "dark"
"#;
        let decoded: AppConfig = toml::from_str(toml_str).expect("parse old config");
        assert!(decoded.organize_by_category);
        assert!(decoded.confirm_before_delete);
        assert!(!decoded.notification_sounds);
        assert_eq!(decoded.proxy_url, None);
        assert!(decoded.excluded_sites.is_empty());
        assert_eq!(decoded.language, "ar");
    }

    #[test]
    fn new_settings_keys_round_trip() {
        let config = AppConfig {
            organize_by_category: false,
            notification_sounds: true,
            proxy_url: Some("socks5://127.0.0.1:1080".to_string()),
            excluded_sites: vec!["example.com".to_string()],
            ..Default::default()
        };
        let encoded = toml::to_string_pretty(&config).expect("serialize");
        let decoded: AppConfig = toml::from_str(&encoded).expect("deserialize");
        assert!(!decoded.organize_by_category);
        assert!(decoded.notification_sounds);
        assert_eq!(decoded.proxy_url.as_deref(), Some("socks5://127.0.0.1:1080"));
        assert_eq!(decoded.excluded_sites, vec!["example.com".to_string()]);
    }

    #[test]
    fn validate_rejects_bad_proxy_urls() {
        let mut config = AppConfig {
            proxy_url: Some("127.0.0.1:8080".to_string()), // no scheme
            ..Default::default()
        };
        assert!(validate_config(&config).is_err());
        config.proxy_url = Some("ftp://127.0.0.1:21".to_string());
        assert!(validate_config(&config).is_err());
        config.proxy_url = Some("http://127.0.0.1:8080".to_string());
        assert!(validate_config(&config).is_ok());
        config.proxy_url = Some("socks5://user:pass@127.0.0.1:1080".to_string());
        assert!(validate_config(&config).is_ok());
        config.proxy_url = None;
        assert!(validate_config(&config).is_ok());
    }

    #[test]
    fn validate_rejects_unknown_accent_and_number_format() {
        let mut config = AppConfig::default();
        assert_eq!(config.accent_color, "blue");
        assert_eq!(config.number_format, "western");
        config.accent_color = "mauve".to_string();
        assert!(validate_config(&config).is_err());
        config.accent_color = "violet".to_string();
        assert!(validate_config(&config).is_ok());
        config.accent_color = "graphite".to_string();
        assert!(validate_config(&config).is_ok());
        config.number_format = "roman".to_string();
        assert!(validate_config(&config).is_err());
        config.number_format = "arabic".to_string();
        assert!(validate_config(&config).is_ok());
    }

    #[test]
    fn wallpaper_defaults_and_validation() {
        let mut config = AppConfig::default();
        assert_eq!(config.wallpaper, "aurora");
        assert!(config.wallpaper_path.is_none());
        for id in ["aurora", "waves", "stars", "image"] {
            config.wallpaper = id.to_string();
            assert!(validate_config(&config).is_ok(), "{id} should be valid");
        }
        config.wallpaper = "nebula".to_string();
        assert!(validate_config(&config).is_err());
        config.wallpaper = "image".to_string();
        config.wallpaper_path = Some("/data/user/0/com.odm.odm_app/files/wallpaper.jpg".into());
        assert!(validate_config(&config).is_ok());
    }

    #[test]
    fn video_defaults_and_validation() {
        let mut config = AppConfig::default();
        assert_eq!(config.video_quality, "best");
        assert_eq!(config.video_audio_format, "mp3");
        assert!(!config.video_subtitles);
        assert!(!config.video_playlist);
        for q in ["best", "1080", "720", "480", "audio"] {
            config.video_quality = q.to_string();
            assert!(validate_config(&config).is_ok(), "{q} should be valid");
        }
        config.video_quality = "8k".to_string();
        assert!(validate_config(&config).is_err());
        config.video_quality = "best".to_string();
        for f in ["mp3", "m4a", "opus", "flac"] {
            config.video_audio_format = f.to_string();
            assert!(validate_config(&config).is_ok(), "{f} should be valid");
        }
        config.video_audio_format = "ogg".to_string();
        assert!(validate_config(&config).is_err());
    }

    #[test]
    fn config_path_ends_with_expected_file() {
        let path = config_path();
        assert_eq!(
            path.file_name().and_then(|name| name.to_str()),
            Some("config.toml")
        );
    }
}

