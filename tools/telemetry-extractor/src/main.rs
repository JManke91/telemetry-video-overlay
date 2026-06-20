// VideoOverlay helper CLI — extracts embedded camera telemetry to JSON.
//
// Usage:  telemetry-extractor <video-file>
//
// On success: prints a single JSON object (see `Output`) to stdout and exits 0.
// On failure (unreadable / unsupported / no telemetry): prints the reason to
// stderr and exits non-zero. The macOS app speaks to this over a plain
// stdin/argv → stdout-JSON IPC (no shared state), so it can be a sandboxed,
// separately-signed helper inside the app bundle. See docs/AUTOSYNC.md §8.5.

use std::sync::{atomic::AtomicBool, Arc};

use serde::Serialize;
use telemetry_parser::tags_impl::{GetWithType, GpsData, GroupId, TagId};
use telemetry_parser::{util, Input};

/// One GPS fix. `t` is the absolute UTC time in seconds (Unix epoch) when the
/// camera embedded it (Tier-1 anchor); `0` means the format had no UTC clock.
#[derive(Serialize)]
struct GpsSample {
    t: f64,
    lat: f64,
    lon: f64,
    alt: f64,
    speed_kmh: f64,
    track: f64,
}

/// One IMU reading, normalized across formats (gyro deg/s, accl m/s²), relative
/// to the start of the recording in milliseconds. Either axis may be absent.
#[derive(Serialize)]
struct ImuSample {
    t_ms: f64,
    gyro: Option<[f64; 3]>,
    accl: Option<[f64; 3]>,
}

#[derive(Serialize)]
struct Output {
    parser: String,
    camera_type: String,
    camera_model: Option<String>,
    has_accurate_timestamps: bool,
    gps: Vec<GpsSample>,
    imu: Vec<ImuSample>,
}

/// Keep the JSON over the pipe bounded: a long high-rate IMU clip (e.g. GoPro at
/// 200 Hz for an hour) would be tens of MB. The cross-correlation never needs
/// more than a few Hz, so we evenly decimate above this count.
const MAX_IMU_SAMPLES: usize = 100_000;

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() < 2 {
        eprintln!("usage: telemetry-extractor <video-file>");
        std::process::exit(2);
    }
    match run(&args[1]) {
        Ok(out) => {
            // Compact JSON — the consumer parses, humans don't read it.
            match serde_json::to_string(&out) {
                Ok(json) => println!("{json}"),
                Err(e) => {
                    eprintln!("serialization error: {e}");
                    std::process::exit(1);
                }
            }
        }
        Err(e) => {
            eprintln!("{e}");
            std::process::exit(1);
        }
    }
}

fn run(path: &str) -> std::io::Result<Output> {
    let mut stream = std::fs::File::open(path)?;
    let filesize = stream.metadata()?.len() as usize;

    let input = Input::from_stream(
        &mut stream,
        filesize,
        path,
        |_| {},
        Arc::new(AtomicBool::new(false)),
    )?;

    // --- GPS (Tier-1 / Tier-3 source) -------------------------------------
    let mut gps = Vec::new();
    if let Some(ref samples) = input.samples {
        for info in samples {
            let Some(ref tag_map) = info.tag_map else { continue };
            let Some(map) = tag_map.get(&GroupId::GPS) else { continue };
            if let Some(arr) = map.get_t(TagId::Data) as Option<&Vec<GpsData>> {
                for g in arr {
                    if !g.is_acquired {
                        continue;
                    }
                    gps.push(GpsSample {
                        t: g.unix_timestamp,
                        lat: g.lat,
                        lon: g.lon,
                        alt: g.altitude,
                        speed_kmh: g.speed,
                        track: g.track,
                    });
                }
            }
        }
    }

    // --- IMU (better Tier-2 probe than optical flow when present) ----------
    // `normalized_imu` unifies orientation/units across every supported format.
    let imu_all = util::normalized_imu(&input, None).unwrap_or_default();
    let stride = (imu_all.len() / MAX_IMU_SAMPLES).max(1);
    let imu = imu_all
        .iter()
        .step_by(stride)
        .map(|d| ImuSample {
            t_ms: d.timestamp_ms,
            gyro: d.gyro,
            accl: d.accl,
        })
        .collect();

    Ok(Output {
        parser: input.parser_name().to_string(),
        camera_type: input.camera_type(),
        camera_model: input.camera_model().cloned(),
        has_accurate_timestamps: input.has_accurate_timestamps(),
        gps,
        imu,
    })
}
