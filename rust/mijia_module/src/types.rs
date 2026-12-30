use serde::{Deserialize, Serialize};

/// 模块配置（口令不在此列：口令只进内存，绝不持久化）
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MijiaConfig {
    pub username: String,
    pub enabled: bool,
    pub interval_secs: u64,
    pub persist: bool,
    pub db_path: String,
}

impl Default for MijiaConfig {
    fn default() -> Self {
        Self {
            username: String::new(),
            enabled: false,
            interval_secs: 300,
            persist: true,
            db_path: String::new(),
        }
    }
}

/// 小米云登录会话（serviceToken/ssecurity/passToken 属敏感凭据，只进本地库，绝不进日志）
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MijiaSession {
    pub user_id: String,
    pub service_token: String,
    pub ssecurity: String,
    pub saved_at: i64,
    /// 长期登录凭据：serviceToken 过期时用它静默换取新会话，避免频繁扫码
    #[serde(default)]
    pub pass_token: String,
    #[serde(default)]
    pub c_user_id: String,
    #[serde(default)]
    pub device_id: String,
}

/// 插座属性坐标（siid/piid）与换算系数
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PlugProps {
    pub switch: Option<(u8, u8)>,
    /// 实时功率坐标；W = raw * power_factor，不同型号可能不同
    pub power: Option<(u8, u8)>,
    pub power_factor: f64,
    /// 累计电量（上电以来总用电量），kWh = raw * energy_cum_factor
    pub energy_cum: Option<(u8, u8)>,
    pub energy_cum_factor: f64,
    /// 当日电量（设备自报，零点清零），kWh = raw * energy_today_factor
    pub energy_today: Option<(u8, u8)>,
    pub energy_today_factor: f64,
    pub voltage: Option<(u8, u8)>,
    /// 电流，A = raw * current_factor
    pub current: Option<(u8, u8)>,
    pub current_factor: f64,
    pub temperature: Option<(u8, u8)>,
}

/// 云端的米家设备（保持云端返回顺序 = 米家 App 排序）
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MijiaDevice {
    pub did: String,
    pub name: String,
    pub model: String,
    pub localip: String,
    pub home_id: String,
    /// 在米家列表中的序号
    pub position: i64,
    /// 是否已支持电量采集（型号在属性映射表内）
    pub supported: bool,
}

/// 单次设备采样。-1.0 表示该设备没有这个属性。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MijiaSample {
    pub timestamp: i64,
    pub power_w: f64,
    pub cumulative_kwh: f64,
    pub today_kwh: f64,
    pub voltage: f64,
    pub current_a: f64,
    pub temperature: f64,
    pub switch_on: bool,
}

/// 设备列表卡片用的「设备 + 最新采样」
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MijiaDeviceOverview {
    pub device: MijiaDevice,
    pub latest: Option<MijiaSample>,
}

/// 功率趋势图的一个桶
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TrendBucket {
    pub label: String,
    pub timestamp: i64,
    pub avg_power: f64,
    pub max_power: f64,
    pub min_power: f64,
    /// 本桶电量（功率梯形积分）
    pub energy_kwh: f64,
}

/// 用电量统计的一个桶（小时/天/月）
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EnergyBucket {
    pub label: String,
    pub timestamp: i64,
    pub energy_kwh: f64,
    pub avg_power: f64,
    pub max_power: f64,
}

/// 用电量统计结果（preset: day/month/year）
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EnergyStats {
    pub did: String,
    pub preset: String,
    /// 区间锚点（本地时间 YYYY-MM-DD / YYYY-MM / YYYY）
    pub anchor: String,
    pub buckets: Vec<EnergyBucket>,
    pub total_kwh: f64,
    pub avg_power: f64,
    pub max_power: f64,
    /// 最大功率出现时刻（本地 HH:MM 或 MM-DD HH:MM）
    pub max_power_at: String,
    /// 区间内开关开启总时长（秒）
    pub on_seconds: i64,
    /// day 预设下：用电量最高的小时（0-23），其它预设为 -1
    pub peak_hour: i64,
    pub sample_count: u64,
}

/// 统计卡片汇总（近似的「今日/昨日/近7天/近30天/近365天」）
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MijiaSummary {
    pub did: String,
    pub today_kwh: f64,
    pub yesterday_kwh: f64,
    pub week_kwh: f64,
    pub month_kwh: f64,
    pub year_kwh: f64,
    pub current_power_w: f64,
    pub today_on_seconds: i64,
    /// 设备自报的当日电量（仅 cuco 类设备有，chuangmi 为 -1）
    pub device_today_kwh: f64,
    pub sample_count: u64,
}

/// 运行时状态
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MijiaStatus {
    pub enabled: bool,
    pub logged_in: bool,
    pub username: String,
    pub device_count: usize,
    pub supported_count: usize,
    pub last_fetch: String,
    pub last_result: String,
    pub polling: bool,
    pub interval_secs: u64,
    /// 会话是否已持久化（决定 UI 是否提示「需重新登录」）
    pub session_saved: bool,
}

impl Default for MijiaStatus {
    fn default() -> Self {
        Self {
            enabled: false,
            logged_in: false,
            username: String::new(),
            device_count: 0,
            supported_count: 0,
            last_fetch: String::new(),
            last_result: String::new(),
            polling: false,
            interval_secs: 300,
            session_saved: false,
        }
    }
}

/// 抓取日志条目
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MijiaFetchLog {
    pub timestamp: String,
    pub success: bool,
    pub message: String,
}
