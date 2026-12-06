use crate::contract::{JointInput, LifetimeOptionsInput, LifetimePoint, LifetimeSummary, MaterialInput};

#[derive(Debug, Clone, Copy)]
struct MaterialAgingProfile {
    is_metal: bool,
    k_def_dry: f64,
    k_def_humid: f64,
    k_mod_dry: f64,
    k_mod_humid: f64,
    sn_slope: f64,
    n_ref: f64,
    s_ref: f64,
}

fn round_to(v: f64, decimals: i32) -> f64 {
    let factor = 10_f64.powi(decimals);
    (v * factor).round() / factor
}

fn profile_from_category(cat: &str) -> Option<MaterialAgingProfile> {
    match cat.trim().to_ascii_lowercase().as_str() {
        "steel" | "baja" => Some(MaterialAgingProfile {
            is_metal: true,
            k_def_dry: 0.0,
            k_def_humid: 0.0,
            k_mod_dry: 1.0,
            k_mod_humid: 0.96,
            sn_slope: 5.0,
            n_ref: 1_000_000.0,
            s_ref: 0.45,
        }),
        "aluminium" | "aluminum" => Some(MaterialAgingProfile {
            is_metal: true,
            k_def_dry: 0.0,
            k_def_humid: 0.0,
            k_mod_dry: 1.0,
            k_mod_humid: 0.97,
            sn_slope: 6.0,
            n_ref: 1_000_000.0,
            s_ref: 0.40,
        }),
        "fibreboard" | "fiberboard" | "mdf_pb" | "particleboard" => Some(MaterialAgingProfile {
            is_metal: false,
            k_def_dry: 2.25,
            k_def_humid: 3.00,
            k_mod_dry: 0.72,
            k_mod_humid: 0.55,
            sn_slope: 7.5,
            n_ref: 80_000.0,
            s_ref: 0.42,
        }),
        "solid_wood" | "kayu_solid" => Some(MaterialAgingProfile {
            is_metal: false,
            k_def_dry: 0.60,
            k_def_humid: 0.80,
            k_mod_dry: 0.85,
            k_mod_humid: 0.72,
            sn_slope: 10.0,
            n_ref: 120_000.0,
            s_ref: 0.48,
        }),
        "engineered_wood" | "plywood" => Some(MaterialAgingProfile {
            is_metal: false,
            k_def_dry: 0.80,
            k_def_humid: 1.00,
            k_mod_dry: 0.80,
            k_mod_humid: 0.66,
            sn_slope: 8.5,
            n_ref: 100_000.0,
            s_ref: 0.45,
        }),
        "brittle_glass_stone" | "brittle" | "glass_stone" => Some(MaterialAgingProfile {
            is_metal: false,
            k_def_dry: 0.0,
            k_def_humid: 0.0,
            k_mod_dry: 0.95,
            k_mod_humid: 0.90,
            sn_slope: 12.0,
            n_ref: 100_000.0,
            s_ref: 0.55,
        }),
        "polymer_acrylic" | "acrylic" | "polymer" => Some(MaterialAgingProfile {
            is_metal: false,
            k_def_dry: 1.20,
            k_def_humid: 1.40,
            k_mod_dry: 0.78,
            k_mod_humid: 0.72,
            sn_slope: 8.0,
            n_ref: 100_000.0,
            s_ref: 0.42,
        }),
        _ => None,
    }
}

fn classify_material(material: &MaterialInput) -> MaterialAgingProfile {
    let mut profile = if let Some(cat) = material.category.as_deref()
        && let Some(explicit) = profile_from_category(cat)
    {
        explicit
    } else {
        let id = material.id.trim().to_ascii_lowercase();
        let name = material.name.trim().to_ascii_lowercase();
        let hay = format!("{id} {name}");

        if id == "besi_hollow_baja"
            || id == "stainless_304"
            || hay.contains("baja")
            || hay.contains("steel")
            || hay.contains("besi")
            || hay.contains("stainless")
        {
            profile_from_category("steel").unwrap()
        } else if id == "aluminium_6063" || hay.contains("alum") {
            profile_from_category("aluminium").unwrap()
        } else if id == "kaca_tempered"
            || id == "batu_granit"
            || hay.contains("kaca")
            || hay.contains("glass")
            || hay.contains("granit")
            || hay.contains("marmer")
        {
            profile_from_category("brittle_glass_stone").unwrap()
        } else if id == "akrilik_pmma" || hay.contains("akrilik") || hay.contains("pmma") {
            profile_from_category("polymer_acrylic").unwrap()
        } else if id == "mdf_18"
            || id == "mdf_hmr_hijau"
            || id == "particle_board_18"
            || hay.contains("mdf")
            || hay.contains("particle")
            || hay.contains("partikel")
        {
            profile_from_category("fibreboard").unwrap()
        } else if id == "kayu_jati"
            || hay.contains("jati")
            || hay.contains("bengkirai")
            || hay.contains("mahoni")
            || hay.contains("meranti")
            || hay.contains("kamper")
            || hay.contains("sungkai")
            || hay.contains("pinus")
            || hay.contains("teak")
            || hay.contains("kayu")
            || hay.contains("wood")
        {
            profile_from_category("solid_wood").unwrap()
        } else if id == "multipleks_20"
            || hay.contains("multipleks")
            || hay.contains("blockboard")
            || hay.contains("plywood")
            || hay.contains("triplex")
        {
            profile_from_category("engineered_wood").unwrap()
        } else if material.elastic_modulus_mpa >= 40_000.0 {
            profile_from_category("steel").unwrap()
        } else {
            profile_from_category("engineered_wood").unwrap()
        }
    };

    if let Some(k1) = material.k_def_sc1
        && k1.is_finite()
        && k1 >= 0.0
    {
        profile.k_def_dry = k1.clamp(0.0, 6.0);
    }
    if let Some(k2) = material.k_def_sc2
        && k2.is_finite()
        && k2 >= 0.0
    {
        profile.k_def_humid = k2.clamp(profile.k_def_dry, 6.0);
    }
    profile
}

pub fn has_knockdown_joint(joints: &[JointInput]) -> bool {
    joints.iter().any(|j| {
        matches!(
            j.mode.trim().to_ascii_lowercase().as_str(),
            "knockdown" | "cam_lock" | "camlock" | "dowel" | "bolt" | "baut"
        )
    })
}

struct EvalContext {
    profile: MaterialAgingProfile,
    is_humid: bool,
    is_wet: bool,
    sustained_frac: f64,
    cyclic_stress_mult: f64,
    eff_cycles_per_year: f64,
    has_knockdown_penalty: bool,
    min_sf: f64,
    max_disp_mm: f64,
    n_f: f64,
}

impl EvalContext {
    fn creep_multiplier(&self, years: f64) -> f64 {
        if self.profile.is_metal || years <= 0.0 {
            return 1.0;
        }
        let base_k_def = if self.is_wet {
            self.profile.k_def_humid * 1.4
        } else if self.is_humid {
            self.profile.k_def_humid
        } else {
            self.profile.k_def_dry
        };
        let joint_bonus = if self.has_knockdown_penalty { 0.20 } else { 0.0 };
        let progress = (years / (years + 1.2)).powf(0.65);
        1.0 + (base_k_def + joint_bonus) * self.sustained_frac * progress
    }

    fn strength_factor(&self, years: f64) -> f64 {
        if years <= 0.0 {
            return 1.0;
        }
        let target_k_mod = if self.is_wet {
            self.profile.k_mod_humid * 0.85
        } else if self.is_humid {
            self.profile.k_mod_humid
        } else {
            self.profile.k_mod_dry
        };
        let time_frac = ((1.0 + 365.0 * years).ln() / (1.0 + 3650.0_f64).ln()).clamp(0.0, 1.15);
        let base_decay = (1.0 - target_k_mod) * time_frac;
        let joint_decay = if self.has_knockdown_penalty {
            let max_drop = if self.profile.is_metal { 0.12 } else { 0.18 };
            max_drop * (years / (years + 1.5))
        } else {
            0.0
        };
        (1.0 - base_decay - joint_decay).max(0.25)
    }

    fn damage_fraction(&self, years: f64) -> f64 {
        if self.min_sf < 1.0 {
            return if years <= 0.0 { 1.0 } else { 1.0 + years };
        }
        if years <= 0.0 {
            return 0.0;
        }
        let cycles = self.eff_cycles_per_year * years;
        let d_cyclic = cycles / self.n_f.max(1.0);

        let sf_t = self.strength_factor(years);
        let stress_ratio = (1.0 / self.min_sf.max(1e-6)) * self.cyclic_stress_mult;
        let sustained_ratio = (stress_ratio / sf_t.max(1e-6))
            * if self.has_knockdown_penalty { 1.15 } else { 1.0 }
            * if self.is_humid { 1.10 } else { 1.0 };

        let d_sustained = if self.profile.is_metal {
            if sustained_ratio >= 1.0 {
                1.0
            } else {
                0.0
            }
        } else if sustained_ratio >= 1.0 {
            1.0 + (sustained_ratio - 1.0)
        } else {
            sustained_ratio.powf(5.5) * (years / 10.0) * self.sustained_frac
        };

        (d_cyclic + d_sustained).max(0.0)
    }

    fn effective_sf(&self, years: f64) -> f64 {
        let sf_decay = self.strength_factor(years);
        let d = self.damage_fraction(years).min(1.5);
        let fatigue_degrade = if d >= 1.0 {
            (1.0 - 0.35 - 0.25 * (d - 1.0)).max(0.10)
        } else {
            1.0 - 0.35 * d
        };
        let mut eff = (self.min_sf * sf_decay * fatigue_degrade).max(0.01);
        if d >= 1.0 && eff >= 1.0 {
            eff = 0.99;
        }
        eff
    }
}

pub fn compute_lifetime_summary(
    material: &MaterialInput,
    min_safety_factor: f64,
    max_displacement_mm: f64,
    joints: &[JointInput],
    options: Option<&LifetimeOptionsInput>,
) -> LifetimeSummary {
    let default_opts = LifetimeOptionsInput::default();
    let opts = options.unwrap_or(&default_opts);

    let usage_mode = if opts.usage_mode.trim().is_empty() {
        "cyclic".to_string()
    } else {
        opts.usage_mode.trim().to_string()
    };
    let environment = if opts.environment.trim().is_empty() {
        "dry_ac".to_string()
    } else {
        opts.environment.trim().to_string()
    };
    let cycles_per_day = if opts.cycles_per_day.is_finite() {
        opts.cycles_per_day.clamp(0.1, 10_000.0)
    } else {
        25.0
    };
    let horizon_years = if opts.horizon_years.is_finite() {
        opts.horizon_years.clamp(0.5, 50.0)
    } else {
        10.0
    };

    let profile = classify_material(material);
    let env_lc = environment.to_ascii_lowercase();
    let is_wet = env_lc.contains("outdoor") || env_lc.contains("wet") || env_lc.contains("basah");
    let is_humid = is_wet
        || env_lc.contains("humid")
        || env_lc.contains("lembab")
        || env_lc.contains("lembap")
        || env_lc.contains("tropical");

    let mode_lc = usage_mode.to_ascii_lowercase();
    let (sustained_frac, cyclic_stress_mult, eff_cycles_per_day) =
        if mode_lc.contains("static")
            || mode_lc.contains("continu")
            || mode_lc.contains("permanen")
            || mode_lc.contains("sustain")
        {
            (0.85, 0.85, (cycles_per_day * 0.25).max(0.5))
        } else if mode_lc.contains("heavy") || mode_lc.contains("berat") {
            (0.60, 1.15, cycles_per_day)
        } else {
            (0.45, 1.0, cycles_per_day)
        };

    let knockdown = has_knockdown_joint(joints);
    let joint_fatigue_mult = if knockdown { 1.30 } else { 1.0 };
    let env_fatigue_mult = if is_wet {
        if profile.is_metal { 1.08 } else { 1.28 }
    } else if is_humid {
        if profile.is_metal { 1.03 } else { 1.15 }
    } else {
        1.0
    };

    let min_sf = min_safety_factor.max(1e-4);
    let stress_ratio = (1.0 / min_sf) * cyclic_stress_mult * joint_fatigue_mult * env_fatigue_mult;
    let n_f = if min_sf < 1.0 || stress_ratio >= 1.0 {
        1.0
    } else {
        let base = profile.n_ref * (profile.s_ref / stress_ratio).powf(profile.sn_slope);
        let high_stress_taper = (1.0 - stress_ratio.powi(3)).max(0.001);
        (base * high_stress_taper).clamp(1.0, 1.0e9)
    };

    let ctx = EvalContext {
        profile,
        is_humid,
        is_wet,
        sustained_frac,
        cyclic_stress_mult,
        eff_cycles_per_year: eff_cycles_per_day * 365.0,
        has_knockdown_penalty: knockdown,
        min_sf,
        max_disp_mm: max_displacement_mm.max(0.0),
        n_f,
    };

    let schedule = [
        (0.0_f64, "Hari ke-1"),
        (0.5_f64, "6 Bulan"),
        (1.0_f64, "1 Tahun"),
        (2.0_f64, "2 Tahun"),
        (5.0_f64, "5 Tahun"),
        (10.0_f64, "10 Tahun"),
    ];

    let timeline_points: Vec<LifetimePoint> = schedule
        .iter()
        .map(|&(years, label)| {
            let creep_mult = ctx.creep_multiplier(years);
            let strength_factor = ctx.strength_factor(years);
            let damage_pct = (ctx.damage_fraction(years) * 100.0).clamp(0.0, 999.9);
            let eff_sf = ctx.effective_sf(years);
            let crack_active = eff_sf < 1.0 || damage_pct >= 100.0;
            let est_disp = ctx.max_disp_mm * creep_mult;
            LifetimePoint {
                years,
                label: label.to_string(),
                creep_multiplier: round_to(creep_mult, 3),
                strength_factor: round_to(strength_factor, 3),
                effective_safety_factor: round_to(eff_sf, 3),
                damage_percent: round_to(damage_pct, 2),
                crack_active,
                estimated_disp_mm: round_to(est_disp, 3),
            }
        })
        .collect();

    let damage_at_horizon = (ctx.damage_fraction(horizon_years) * 100.0).clamp(0.0, 999.9);
    let creep_at_horizon = ctx.creep_multiplier(horizon_years);

    // Solve t_fail in [0, 200] years where damage >= 1.0 or effective_sf < 1.0.
    let t_fail_years = if min_sf < 1.0 {
        0.0
    } else if ctx.damage_fraction(200.0) < 1.0 && ctx.effective_sf(200.0) >= 1.0 {
        200.0
    } else {
        let mut lo = 0.0_f64;
        let mut hi = 200.0_f64;
        for _ in 0..40 {
            let mid = 0.5 * (lo + hi);
            if ctx.damage_fraction(mid) >= 1.0 || ctx.effective_sf(mid) < 1.0 {
                hi = mid;
            } else {
                lo = mid;
            }
        }
        hi
    };

    let estimated_safe_years_min = if min_sf < 1.0 {
        0.0
    } else {
        round_to((t_fail_years * 0.75).clamp(0.0, 50.0), 1)
    };
    let estimated_safe_years_max = if min_sf < 1.0 {
        0.0
    } else {
        round_to((t_fail_years * 1.15).clamp(estimated_safe_years_min, 60.0), 1)
    };
    let estimated_safe_cycles = if min_sf < 1.0 {
        0
    } else {
        let by_time = t_fail_years * ctx.eff_cycles_per_year;
        n_f.min(by_time).round().clamp(1.0, 50_000_000.0) as u64
    };

    let env_label = if is_wet {
        "luar ruang / basah"
    } else if is_humid {
        "lembab normal"
    } else {
        "ruang kering ber-AC"
    };
    let knockdown_note = if knockdown {
        " Memperhitungkan penalti pelonggaran sambungan knockdown."
    } else {
        ""
    };

    let summary_text = if min_sf < 1.0 {
        format!(
            "Beban awal sudah melampaui batas aman (SF {:.2}x < 1.0). Risiko kegagalan segera pada hari ke-1.{knockdown_note}",
            min_sf
        )
    } else if estimated_safe_years_min >= 50.0 {
        format!(
            "Estimasi umur pakai sangat panjang (> {:.1} tahun, ~{} siklus) pada kondisi {env_label} ({:.1} siklus/hari).{knockdown_note}",
            estimated_safe_years_min, estimated_safe_cycles, cycles_per_day
        )
    } else {
        format!(
            "Estimasi umur pakai {:.1}–{:.1} tahun (~{} siklus) pada kondisi {env_label} ({:.1} siklus/hari).{knockdown_note}",
            estimated_safe_years_min,
            estimated_safe_years_max,
            estimated_safe_cycles,
            cycles_per_day
        )
    };

    LifetimeSummary {
        label_required: "Estimasi umur pakai",
        usage_mode,
        environment,
        cycles_per_day: round_to(cycles_per_day, 2),
        horizon_years: round_to(horizon_years, 2),
        estimated_safe_years_min,
        estimated_safe_years_max,
        estimated_safe_cycles,
        damage_at_horizon_percent: round_to(damage_at_horizon, 2),
        creep_deflection_factor_at_horizon: round_to(creep_at_horizon, 3),
        has_knockdown_penalty: knockdown,
        summary_text,
        timeline_points,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample_mat(id: &str, name: &str, e: f64, strength: f64) -> MaterialInput {
        MaterialInput {
            id: id.to_string(),
            name: name.to_string(),
            elastic_modulus_mpa: e,
            poisson_ratio: 0.35,
            bending_strength_mpa: strength,
            density_kg_m3: Some(680.0),
            ..Default::default()
        }
    }

    #[test]
    fn explicit_category_and_kdef_override_take_precedence() {
        let mut custom = sample_mat("custom_uji_1", "Papan Khusus XYZ", 3200.0, 26.0);
        custom.category = Some("fibreboard".to_string());
        custom.k_def_sc1 = Some(1.50);
        custom.k_def_sc2 = Some(2.25);

        let dry_opts = LifetimeOptionsInput {
            usage_mode: "static".to_string(),
            cycles_per_day: 10.0,
            environment: "dry_ac".to_string(),
            horizon_years: 10.0,
        };
        let res = compute_lifetime_summary(&custom, 2.2, 5.0, &[], Some(&dry_opts));
        assert!(res.creep_deflection_factor_at_horizon > 1.8);

        let mut glass = sample_mat("custom_kaca", "Kaca Panel Kustom", 70_000.0, 120.0);
        glass.category = Some("brittle_glass_stone".to_string());
        let res_glass = compute_lifetime_summary(&glass, 2.2, 1.0, &[], Some(&dry_opts));
        assert!((res_glass.creep_deflection_factor_at_horizon - 1.0).abs() < 1e-6);
    }

    fn knockdown_joint() -> JointInput {
        JointInput {
            id: "j1".to_string(),
            part_a_id: "a".to_string(),
            part_b_id: "b".to_string(),
            mode: "knockdown".to_string(),
            contact_points_mm: vec![],
            contact_normal: None,
            area_mm2: None,
            gap_mm: None,
            tolerance_mm: 1.5,
        }
    }

    #[test]
    fn lifetime_physics_consistency() {
        let mpx = sample_mat("multipleks_20", "Multipleks 20 mm", 9858.0, 35.0);
        let dry_opts = LifetimeOptionsInput {
            usage_mode: "cyclic".to_string(),
            cycles_per_day: 25.0,
            environment: "dry_ac".to_string(),
            horizon_years: 10.0,
        };
        let humid_opts = LifetimeOptionsInput {
            environment: "humid_normal".to_string(),
            ..dry_opts.clone()
        };

        let res_dry = compute_lifetime_summary(&mpx, 2.5, 4.0, &[], Some(&dry_opts));
        let res_humid = compute_lifetime_summary(&mpx, 2.5, 4.0, &[], Some(&humid_opts));
        assert_eq!(res_dry.label_required, "Estimasi umur pakai");
        assert_eq!(res_dry.timeline_points.len(), 6);
        assert_eq!(res_dry.timeline_points[0].label, "Hari ke-1");
        assert_eq!(res_dry.timeline_points[5].label, "10 Tahun");
        assert!(
            res_humid.creep_deflection_factor_at_horizon
                >= res_dry.creep_deflection_factor_at_horizon
        );
        assert!(res_humid.damage_at_horizon_percent >= res_dry.damage_at_horizon_percent);
        assert!(res_humid.estimated_safe_years_min <= res_dry.estimated_safe_years_min);

        let res_low_sf = compute_lifetime_summary(&mpx, 1.35, 10.0, &[], Some(&dry_opts));
        assert!(res_low_sf.estimated_safe_years_max < res_dry.estimated_safe_years_min);
        assert!(res_low_sf.estimated_safe_cycles < res_dry.estimated_safe_cycles);

        let res_kd = compute_lifetime_summary(&mpx, 2.5, 4.0, &[knockdown_joint()], Some(&dry_opts));
        assert!(res_kd.has_knockdown_penalty);
        assert!(res_kd.estimated_safe_years_min < res_dry.estimated_safe_years_min);
        assert!(res_kd.estimated_safe_cycles < res_dry.estimated_safe_cycles);

        let steel = sample_mat("besi_hollow_baja", "Besi Hollow Baja", 200_000.0, 250.0);
        let res_steel = compute_lifetime_summary(&steel, 2.5, 1.0, &[], Some(&humid_opts));
        assert!((res_steel.creep_deflection_factor_at_horizon - 1.0).abs() < 1e-6);

        let alu = sample_mat("aluminium_6063", "Aluminium 6063", 69_000.0, 160.0);
        let res_alu = compute_lifetime_summary(&alu, 2.5, 1.0, &[], Some(&humid_opts));
        assert!((res_alu.creep_deflection_factor_at_horizon - 1.0).abs() < 1e-6);
    }
}
