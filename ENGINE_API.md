# واجهة برمجة المحرك (Engine API)

توضّح هذه الوثيقة الواجهة العامة لمحرك Rust التي سيستخدمها تطبيق Flutter
عبر Flutter Rust Bridge، وكذلك سطر الأوامر.

## نظرة عامة

| المكوّن | الدعم |
|---------|-------|
| HTTP/1.1 | ✅ عبر `reqwest` |
| HTTP/2 | ✅ مع ALPN |
| HTTP/3 (QUIC) | ✅ عبر `reqwest` + `quinn` (يُجرَّب تلقائياً ثم يعود إلى HTTP/2) |
| FTP / FTPS | ✅ عبر `suppaftp` مع `rustls` (AUTH TLS) |
| اتصالات متعددة | ✅ حتى 64 جزءاً، كل جزء في مهمة tokio مستقلة |
| الاستكمال (Resume) | ✅ من ملف `.part` + ملف حالة للأجزاء |
| التحقق من التجزئة | ✅ MD5 / SHA-1 / SHA-256 / CRC-32 |
| حد السرعة | ✅ دلو رموز مشترك بين كل الاتصالات |
| إعادة المحاولة | ✅ تراجع أسي (exponential backoff) |
| الأحداث | ✅ بث `broadcast` لكل تحميل |

## المحرك (Engine)

```rust
pub struct Engine { /* ... */ }

impl Engine {
    pub fn new(db: Option<mdm_db::Database>) -> Self;
    pub fn with_config(db: Option<mdm_db::Database>, config: AppConfig) -> Self;
    pub fn config(&self) -> &AppConfig;

    pub async fn start_download(
        &self,
        url: Url,
        destination: PathBuf,
        options: DownloadOptions,
    ) -> Result<String, EngineError>;

    pub async fn pause_download(&self, id: &str) -> Result<(), EngineError>;
    pub async fn resume_download(&self, id: &str) -> Result<(), EngineError>;
    pub async fn cancel_download(&self, id: &str) -> Result<(), EngineError>;

    pub async fn get_download(&self, id: &str) -> Option<Download>;
    pub async fn get_all_downloads(&self) -> Vec<String>;
    pub async fn forget_download(&self, id: &str) -> bool;
    pub async fn subscribe_events(
        &self,
        id: &str,
    ) -> Option<tokio::sync::broadcast::Receiver<EngineEvent>>;
}
```

`start_download` يفحص الخادم أولاً (HEAD ثم طلب Range صغير عند الحاجة)، ينشئ
سجل التحميل، ثم يشغّل النقل في مهمة خلفية ويعيد المعرّف فوراً.

### خيارات التحميل (DownloadOptions)

```rust
pub struct DownloadOptions {
    pub max_connections: u32,              // افتراضي 8 (حد أقصى فعلي 64 جزءاً)
    pub speed_limit: Option<u64>,          // بايت/ثانية، None = غير محدود
    pub category: DownloadCategory,
    pub priority: DownloadPriority,
    pub expected_checksum: Option<String>,
    pub checksum_algorithm: Option<String>, // md5 | sha1 | sha256 | crc32
    pub tags: Vec<String>,
    pub source: DownloadSource,             // Ui | Browser | CommandLine | Api | Import
}
```

بُنّائات مساعدة:

```rust
DownloadOptions::default()
DownloadOptions::for_category(DownloadCategory::Video)
    .with_connections(8)
    .with_speed_limit(Some(2_000_000))
    .with_checksum("sha256", "...")
```

إذا كانت `speed_limit = None` يستخدم المحرك `AppConfig::default_speed_limit`.
الملف النهائي لا يُستبدل أبداً: عند وجود اسم مطابق يُضاف `(1)`، `(2)` ...

## كائن التحميل (Download)

```rust
pub struct Download {
    pub id: Uuid,
    pub url: Url,
    pub final_url: Url,
    pub destination: PathBuf,
    pub part_path: PathBuf,       // "<destination>.part"
    pub total_size: u64,
    pub downloaded: u64,
    pub status: DownloadStatus,
    pub category: DownloadCategory,
    pub priority: DownloadPriority,
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
    pub completed_at: Option<DateTime<Utc>>,
    pub error_message: Option<String>,
    pub expected_checksum: Option<String>,
    pub checksum_algorithm: Option<String>,
    pub max_connections: u32,
    pub speed_limit: Option<u64>,
    pub segments: Vec<Segment>,
    pub tags: Vec<String>,
    pub source: DownloadSource,
}
```

دوال مساعدة:

- `download.progress()` → `f64` بين 0.0 و1.0
- `download.progress_percent()` → `f64` بين 0 و100
- `download.is_terminal()` → اكتمل / فشل / أُلغي
- `download.is_resumable()` → يمكن استكماله

## الحالات (DownloadStatus)

`Queued` → `Downloading` → (`Paused` ↔ `Downloading`) → `Completed`
أو `Failed` / `Cancelled`. تُستخدم `Retrying` و`Checking` لحالات إعادة المحاولة
والتحقق من ملف موجود.

## الأحداث (EngineEvent)

```rust
pub enum EngineEvent {
    Started { download_id: String },
    Progress { download_id: String, downloaded: u64, total: u64, speed_bps: u64 },
    Paused { download_id: String },
    Resumed { download_id: String },
    Retrying { download_id: String, attempt: u32, delay_ms: u64, error: String },
    Completed { download_id: String },
    Failed { download_id: String, error: String },
    Cancelled { download_id: String },
}
```

- تُبثّ `Progress` كل 250 مللي ثانية، والسرعة هي معدل اللحظة (وليس المتوسط).
- القناة من نوع `broadcast`؛ يجب الاشتراك **قبل** بدء التحميل إن أردت عدم فقدان
  الأحداث الأولى، أو الاعتماد على `get_download` للاستعلام عن الحالة.

## الاستكمال (Resume)

- **اتصال واحد:** يستأنف من طول ملف `.part` باستخدام ترويسة `Range`.
- **اتصالات متعددة:** يُحفظ موضع كل جزء في `<destination>.part.state` (JSON)
  كل ثانية وعند الإيقاف/الإلغاء. عند إعادة التشغيل تُقرأ المواضع ويُتحقق من
  مطابقة حجم الملف وتقسيمه، وإلا يبدأ التحميل من جديد بأمان.
- الإيقاف المؤقت يوقف القراءة فقط؛ الاتصالات تبقى مفتوحة ويُستأنف فوراً.
- الإلغاء يوقف العمال ويُبقي ملفات `.part` للاستكمال لاحقاً.

## إعادة المحاولة (RetryPolicy)

```rust
pub struct RetryPolicy {
    pub max_retries: u32,   // افتراضي 5
    pub base_delay: Duration, // افتراضي 500ms
    pub max_delay: Duration,  // افتراضي 30s
}
```

- التأخير = `base_delay × 2^(attempt-1)` بحد أقصى `max_delay`.
- تُعاد المحاولة على: أخطاء الشبكة، و`408, 425, 429, 500, 502, 503, 504`.
- لا تُعاد المحاولة على أخطاء العميل الدائمة مثل `404` أو `403`.
- يُحترم ترويسة `Retry-After` (بصيغة الثواني).

## حد السرعة (SpeedLimiter)

دلو رموز واحد يتشاركه كل عمال الأجزاء. السعة = ثانية واحدة من الحركة، لذا
يسمح بانفجار قصير ثم يثبّت المتوسط على الحد المطلوب. `None` أو `0` = بلا حد.

## التحقق من التجزئة

```rust
pub enum ChecksumAlgorithm { Md5, Sha1, Sha256, Crc32 }

pub fn hash_bytes(algorithm: ChecksumAlgorithm, data: &[u8]) -> String;
pub async fn hash_file(path: &Path, algorithm: ChecksumAlgorithm) -> Result<String, ChecksumError>;
pub async fn verify_file(path: &Path, algorithm: ChecksumAlgorithm, expected: &str) -> Result<(), ChecksumError>;
```

يتم التجزئة على شكل تدفّق (64 KiB لكل قراءة) وليس بتحميل الملف كاملاً في الذاكرة.
عند فشل التحقق يُعلَّم التحميل `Failed` ويبقى ملف `.part` للفحص.

## الأخطاء (EngineError)

| الخطأ | المعنى |
|-------|-------|
| `Io(error)` | خطأ قراءة/كتابة ملف |
| `UrlParse(error)` | رابط غير صالح |
| `Network(message)` | خطأ شبكة (قابل لإعادة المحاولة) |
| `HttpStatus { status, url }` | رمز HTTP غير متوقع |
| `Ftp(message)` | خطأ بروتوكول FTP |
| `NotFound(id)` | التحميل غير موجود |
| `InvalidState(message)` | حالة غير صالحة |
| `UnsupportedProtocol(scheme)` | مخطط غير مدعوم |
| `Checksum(error)` | فشل التحقق من التجزئة |

## مثال (Rust)

```rust
use mdm_engine::{DownloadOptions, Engine};

let engine = Engine::new(None);
let id = engine
    .start_download(
        "https://example.com/file.zip".parse()?,
        "/downloads/file.zip".into(),
        DownloadOptions::default()
            .with_connections(8)
            .with_checksum("sha256", "…"),
    )
    .await?;

let mut events = engine.subscribe_events(&id).await.unwrap();
while let Ok(event) = events.recv().await {
    println!("{event:?}");
    if matches!(event, mdm_engine::EngineEvent::Completed { .. }) {
        break;
    }
}
```

## قاعدة البيانات (odm-db)

| الجدول | الغرض |
|-------|-------|
| `downloads` | سجل التحميلات الأساسية |
| `download_segments` | أجزاء التحميل للاستكمال |
| `download_events` | سجل أحداث كل تحميل |
| `settings` | إعدادات التطبيق (key-value) |
| `categories` | تصنيفات المستخدم المخصصة |
| `queues` / `queue_items` | طوابير التحميل |
| `download_history` | سجل التحميلات (ميزة التوصيات الذكية 11) |
| `recommendations` | التوصيات الذكية (ميزة 11) |

## الاختبارات

```bash
cargo test -p odm-core        # النماذج والإعدادات
cargo test -p odm-engine      # التجزئة، الحد، الإعادة، التخطيط، وHTTP محلي فعلي
```

اختبارات المحرك تتضمن خادم HTTP/1.1 محلياً يدعم `Range` وتغطي:
تحميلاً متعدد الاتصالات، استكمالاً من `.part`، تحقق تجزئة ناجحاً وفاشلاً،
وعدم استبدال ملف موجود.

## الخطوة التالية

1. ربط Flutter Rust Bridge بهذه الواجهة.
2. تصميم واجهة Flutter (بعد موافقة صريحة على التصميم).
