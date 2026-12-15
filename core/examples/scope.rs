use node_core::{
    compute_pose, Geometry, NormalFacing, OrientationMethod, Plane, PoseConfig, PoseError, Vec3,
};
use OrientationMethod::{NormalReferenceX, ShortestArc};

const N: usize = 4096;

fn geometry(x: f64, y: f64, z: f64) -> Geometry {
    Geometry {
        centroid: Vec3 {
            x: 0.,
            y: 0.,
            z: 1.,
        },
        plane: Plane {
            normal: Vec3 { x, y, z },
            distance: 0.,
        },
        point_count: 3,
    }
}

fn config(method: OrientationMethod) -> PoseConfig {
    PoseConfig {
        method,
        normal_facing: NormalFacing::AsGiven,
        min_points: 3,
        min_singular_angle_deg: 0.,
    }
}

fn errors(method: OrientationMethod, theta: f64, sigma: f64) -> [f64; 3] {
    let cfg = config(method);
    let (s, c) = theta.to_radians().sin_cos();
    let truth = compute_pose(&geometry(s, 0., -c), &cfg).unwrap();
    let a = truth.orientation;
    let mut state = 42_u64;
    let mut uniform = || {
        state = state.wrapping_mul(6364136223846793005).wrapping_add(1);
        ((state >> 11) as f64 + 0.5) / (1_u64 << 53) as f64
    };
    let mut sums = [0.; 3];
    for _ in 0..N {
        let r = sigma.to_radians() * (-2. * uniform().ln()).sqrt();
        let (u, v) = (std::f64::consts::TAU * uniform()).sin_cos();
        let (sr, cr) = r.sin_cos();
        let g = geometry(s * cr + c * sr * u, sr * v, -c * cr + s * sr * u);
        let p = compute_pose(&g, &cfg).unwrap();
        let b = p.orientation;
        let w = a.w * b.w + a.x * b.x + a.y * b.y + a.z * b.z;
        let z = a.w * b.z - a.z * b.w - a.x * b.y + a.y * b.x;
        let normal = (s * p.normal.x - c * p.normal.z).clamp(-1., 1.).acos();
        let twist = 2. * z.abs().atan2(w.abs());
        let rotation = 2. * w.abs().min(1.).acos();
        for (sum, error) in sums.iter_mut().zip([normal, twist, rotation]) {
            *sum += error.to_degrees().powi(2);
        }
    }
    sums.map(|sum| (sum / N as f64).sqrt())
}

fn verdict(pass: bool) -> &'static str {
    if pass {
        "PASS"
    } else {
        "FAIL"
    }
}

fn angles(method: OrientationMethod, limit: f64) {
    let cfg = PoseConfig {
        min_singular_angle_deg: limit,
        ..config(method)
    };
    let name = match method {
        NormalReferenceX => "normal_reference_x",
        ShortestArc => "shortest_arc",
    };
    let mut accurate = Vec::new();
    let mut unmarked = Vec::new();
    for theta in [
        0, 1, 5, 10, 11, 12, 15, 30, 45, 60, 75, 78, 79, 80, 83, 84, 85, 89, 90,
    ] {
        let mut normal = 0_f64;
        let mut twist = 0_f64;
        let mut clear = true;
        for sign in [-1., 1.] {
            let angle = sign * theta as f64;
            let [n, t, _] = errors(method, angle, 0.5);
            normal = normal.max(n);
            twist = twist.max(t);
            let (s, c) = angle.to_radians().sin_cos();
            let distance = match method {
                NormalReferenceX => 90. - angle.abs(),
                ShortestArc => angle.abs(),
            };
            let pose = compute_pose(&geometry(s, 0., -c), &cfg).unwrap();
            match pose.near_singular_angle_deg {
                None => assert!(distance >= limit && n <= 1. && t <= 5.),
                Some(angle_deg) => {
                    assert!(distance < limit && (angle_deg - distance).abs() < 1e-12);
                    clear = false;
                }
            }
        }
        let pass = normal <= 1. && twist <= 5.;
        if pass {
            accurate.push(theta);
        }
        if clear {
            unmarked.push(theta);
        }
        let result = if clear { "OK" } else { "NearSingular" };
        println!(
            "{name} θ=±{theta} normal={normal:.3} twist={twist:.3} {} {result}",
            verdict(pass)
        );
    }
    let range = |v: &[i32]| format!("{}～{}°", v[0], v.last().unwrap());
    println!("SUMMARY | 傾角 θ（`{name}`） | 0～90°，朝 ±X，σ＝0.5° | 法向量 RMS ≤1°、繞法向量 RMS ≤5° | 誤差合格 {}，預設未標記 {} | 與奇異方向夾角 <{limit}° 照樣輸出並標記 `NearSingular`，下游不得依賴繞法向量的旋轉 | `just scope` |", range(&accurate), range(&unmarked));

    let mut last = 0;
    for sigma in 0..=10 {
        let [_, _, r] = errors(method, 45., sigma as f64);
        if r <= 5. {
            last = sigma;
        }
        println!("{name} σ={sigma} rotation={r:.3} {}", verdict(r <= 5.));
    }
    println!("SUMMARY | 法向量雜訊（`{name}`） | θ＝45°，σ＝0～10°，間隔 1° | 姿態 RMS ≤5° | σ ≤{last}° 合格，{}° 起超標 | 輸入無 σ，僅依單筆幾何檢查 | `just scope` |", last + 1);
}

fn inputs(limit: f64, min_points: usize) {
    let cfg = PoseConfig {
        min_points,
        min_singular_angle_deg: limit,
        normal_facing: NormalFacing::TowardCamera,
        ..config(NormalReferenceX)
    };
    let g = geometry(0., 0., -1.);
    for count in 0..=4 {
        let result = compute_pose(
            &Geometry {
                point_count: count,
                ..g
            },
            &cfg,
        )
        .map(|_| ());
        let expected = if count < min_points {
            Err(PoseError::TooFewPoints {
                count,
                min: min_points,
            })
        } else {
            Ok(())
        };
        println!("count={count} {result:?} {}", verdict(result == expected));
        assert_eq!(result, expected);
    }
    println!("SUMMARY | 點數 | 0～4 | ≥ `min_points` | {min_points}～4 通過 | 低於 {min_points} 回報 `TooFewPoints` | `just scope` |");

    for len in [
        1e-12,
        1e-11,
        1e-10,
        1e-9,
        1e-8,
        1e-7,
        1e-6,
        f64::NAN,
        f64::INFINITY,
        f64::NEG_INFINITY,
    ] {
        let result = compute_pose(&geometry(0., 0., -len), &cfg).map(|_| ());
        let expected = if len.is_finite() && len >= 1e-9 {
            Ok(())
        } else {
            Err(PoseError::DegenerateNormal)
        };
        println!("normal={len:e} {result:?} {}", verdict(result == expected));
        assert_eq!(result, expected);
    }
    println!("SUMMARY | 法向量長度 | 1e-12～1e-6（十倍取樣）、NaN、±inf | 分量有限且長度 ≥1e-9 | 1e-9～1e-6 通過 | 過短或非有限回報 `DegenerateNormal` | `just scope` |");
    for z in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
        let mut bad = g;
        bad.centroid.z = z;
        let result = compute_pose(&bad, &cfg);
        let expected = Err(PoseError::NonFiniteCentroid);
        println!("z={z:e} {result:?} {}", verdict(result == expected));
        assert_eq!(result, expected);
    }
    println!("SUMMARY | 非有限中心點 | z＝NaN、±inf | 一律拒絕 | 3/3 拒絕 | `NonFiniteCentroid` | `just scope` |");

    for z in [
        1e-200, 1e-3, 1e-2, 1e-1, 1., 10., 1e2, 1e3, 1e4, 1e5, 1e6, 1e200,
    ] {
        let mut far = geometry(0., 1., 1e-200);
        far.centroid.z = z;
        let p = compute_pose(&far, &cfg).unwrap();
        let q = p.orientation;
        let q_len = q.x.hypot(q.y).hypot(q.z.hypot(q.w));
        let correct = p.position == far.centroid
            && p.normal
                == Vec3 {
                    x: 0.,
                    y: -1.,
                    z: -1e-200,
                }
            && (q_len - 1.).abs() < 1e-12;
        println!(
            "z={z:e} position={:e} normal_y={} normal_z={:e} |q|={q_len:.6} {}",
            p.position.z,
            p.normal.y,
            p.normal.z,
            verdict(correct)
        );
        assert!(correct);
    }
    println!("SUMMARY | 中心點距離 | z＝1e-3～1e6（十倍取樣）、1e-200、1e200 | 位置相等、單位法向量翻轉正確、四元數長度誤差 <1e-12 | 12/12 通過 | 無有限距離上限檢查，非有限回報 `NonFiniteCentroid` | `just scope` |");
}

fn main() {
    let mut args = std::env::args().skip(1);
    let limit = args.next().unwrap().parse().unwrap();
    let min_points = args.next().unwrap().parse().unwrap();
    println!("seed=42 N={N} degrees RMS");
    for method in [NormalReferenceX, ShortestArc] {
        angles(method, limit);
    }
    inputs(limit, min_points);
}
