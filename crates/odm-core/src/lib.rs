//! Core models and configuration for Our Download Manager.
//! Shared data structures used by the engine, database, and UI layers.

pub mod models;
pub mod config;

pub use models::{
    Download, DownloadStatus, DownloadCategory, DownloadPriority, Segment,
    DownloadEvent, AppConfig, UserSettings, DownloadHistory, Recommendation,
    status_from_str, category_from_str, priority_from_str, source_from_str, event_type_from_str,
};
