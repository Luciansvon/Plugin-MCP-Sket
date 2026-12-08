use sketchup_plugin_backend::contract::{
    AnalyzeStressInput, AssemblyPartInput, ConstraintInput, JointInput, LifetimeOptionsInput,
    LoadInput, MaterialInput, MeshOptionsInput, RecomputeLifetimeInput, SolverOptionsInput,
    SurfaceGeometryInput,
};
use sketchup_plugin_backend::{
    Command, JobResult, Outcome, Request, SCHEMA_VERSION, solve as raw_solve,
};
use std::collections::BTreeSet;
use std::sync::Mutex;

static SOLVE_LOCK: Mutex<()> = Mutex::new(());

fn solve(request: &Request) -> Outcome {
    let _guard = SOLVE_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    raw_solve(request)
}

fn make_box_geometry(lx: f64, ly: f64, lz: f64, offset: [f64; 3]) -> SurfaceGeometryInput {
    let [ox, oy, oz] = offset;
    let vertices_mm = vec![
        [ox, oy, oz],
        [ox + lx, oy, oz],
        [ox + lx, oy + ly, oz],
        [ox, oy + ly, oz],
        [ox, oy, oz + lz],
        [ox + lx, oy, oz + lz],
        [ox + lx, oy + ly, oz + lz],
        [ox, oy + ly, oz + lz],
    ];
    let triangles = vec![
        [0, 2, 1],
        [0, 3, 2],
        [4, 5, 6],
        [4, 6, 7],
        [0, 1, 5],
        [0, 5, 4],
        [2, 3, 7],
        [2, 7, 6],
        [0, 4, 7],
        [0, 7, 3],
        [1, 2, 6],
        [1, 6, 5],
    ];
    SurfaceGeometryInput {
        vertices_mm,
        triangles,
        part_name: Some("test-box".to_string()),
    }
}

fn dummy_request(command: Command) -> Request {
    Request {
        schema_version: SCHEMA_VERSION,
        job_id: "0".repeat(32),
        command,
    }
}

fn cantilever_input(solver_dir: Option<String>) -> AnalyzeStressInput {
    AnalyzeStressInput {
        case_id: Some("KASUS-01-PAPAN-KANTILEVER".to_string()),
        solver_dir,
        geometry: make_box_geometry(1381.0, 994.0, 20.0, [0.0, 0.0, 0.0]),
        material: MaterialInput {
            id: "multipleks_20".to_string(),
            name: "Multipleks 20 mm".to_string(),
            elastic_modulus_mpa: 9858.0,
            poisson_ratio: 0.35,
            bending_strength_mpa: 35.0,
            density_kg_m3: Some(680.0),
            ..Default::default()
        },
        constraints: vec![ConstraintInput {
            id: "fixed_1".to_string(),
            constraint_type: "fixed".to_string(),
            label: Some("Bidang 994 x 20 mm".to_string()),
            part_id: None,
            polygon_mm: vec![
                [0.0, 0.0, 0.0],
                [0.0, 994.0, 0.0],
                [0.0, 994.0, 20.0],
                [0.0, 0.0, 20.0],
            ],
            holes_mm: vec![],
            plane_normal: [-1.0, 0.0, 0.0],
            selection_tolerance_mm: 0.5,
        }],
        loads: vec![LoadInput {
            id: "force_1".to_string(),
            entity_type: "Edge".to_string(),
            label: Some("Tepi 994 mm (-Z)".to_string()),
            part_id: None,
            force_n: 150.0,
            direction_vector: [0.0, 0.0, -1.0],
            segment_mm: Some([[1381.0, 0.0, 20.0], [1381.0, 994.0, 20.0]]),
            polygon_mm: None,
            holes_mm: vec![],
            plane_normal: None,
            selection_tolerance_mm: 0.5,
        }],
        gravity: Default::default(),
        mesh_options: MeshOptionsInput::default(),
        solver_options: SolverOptionsInput::default(),
        parts: vec![],
        joints: vec![],
        lifetime_options: None,
    }
}

fn wood_material() -> MaterialInput {
    MaterialInput {
        id: "multipleks_20".to_string(),
        name: "Multipleks 20 mm".to_string(),
        elastic_modulus_mpa: 9858.0,
        poisson_ratio: 0.35,
        bending_strength_mpa: 35.0,
        density_kg_m3: Some(680.0),
        ..Default::default()
    }
}

fn steel_material() -> MaterialInput {
    MaterialInput {
        id: "besi_hollow_baja".to_string(),
        name: "Besi Hollow Baja".to_string(),
        elastic_modulus_mpa: 200_000.0,
        poisson_ratio: 0.30,
        bending_strength_mpa: 250.0,
        density_kg_m3: Some(7850.0),
        ..Default::default()
    }
}

fn make_table_assembly(mode: &str, leg_material: MaterialInput) -> AnalyzeStressInput {
    let top_geom = make_box_geometry(600.0, 400.0, 20.0, [0.0, 0.0, 700.0]);
    let leg_positions = [
        ("leg_fl", "Kaki Depan Kiri", [0.0, 0.0, 0.0]),
        ("leg_fr", "Kaki Depan Kanan", [560.0, 0.0, 0.0]),
        ("leg_br", "Kaki Belakang Kanan", [560.0, 360.0, 0.0]),
        ("leg_bl", "Kaki Belakang Kiri", [0.0, 360.0, 0.0]),
    ];

    let mut parts = vec![AssemblyPartInput {
        id: "top".to_string(),
        name: "Daun Meja".to_string(),
        geometry: top_geom,
        material: wood_material(),
    }];
    let mut constraints = Vec::new();
    let mut joints = Vec::new();

    for (idx, (id, name, [ox, oy, oz])) in leg_positions.iter().enumerate() {
        parts.push(AssemblyPartInput {
            id: (*id).to_string(),
            name: (*name).to_string(),
            geometry: make_box_geometry(40.0, 40.0, 700.0, [*ox, *oy, *oz]),
            material: leg_material.clone(),
        });
        constraints.push(ConstraintInput {
            id: format!("fix_{id}"),
            constraint_type: "fixed".to_string(),
            label: Some((*name).to_string()),
            part_id: Some((*id).to_string()),
            polygon_mm: vec![
                [*ox, *oy, 0.0],
                [*ox + 40.0, *oy, 0.0],
                [*ox + 40.0, *oy + 40.0, 0.0],
                [*ox, *oy + 40.0, 0.0],
            ],
            holes_mm: vec![],
            plane_normal: [0.0, 0.0, -1.0],
            selection_tolerance_mm: 0.5,
        });
        joints.push(JointInput {
            id: format!("joint_{idx}"),
            part_a_id: (*id).to_string(),
            part_b_id: "top".to_string(),
            mode: mode.to_string(),
            contact_points_mm: if mode == "knockdown" {
                vec![[*ox + 20.0, *oy + 20.0, 700.0]]
            } else {
                vec![]
            },
            contact_normal: Some([0.0, 0.0, 1.0]),
            area_mm2: Some(1600.0),
            gap_mm: Some(0.0),
            tolerance_mm: 1.5,
        });
    }

    AnalyzeStressInput {
        case_id: Some(format!("TABLE-4LEG-{mode}")),
        solver_dir: None,
        geometry: SurfaceGeometryInput::default(),
        material: MaterialInput::default(),
        constraints,
        loads: vec![
            LoadInput {
                id: "load_center".to_string(),
                entity_type: "Face".to_string(),
                label: Some("Beban Tengah Meja".to_string()),
                part_id: Some("top".to_string()),
                force_n: 800.0,
                direction_vector: [0.0, 0.0, -1.0],
                segment_mm: None,
                polygon_mm: Some(vec![
                    [200.0, 100.0, 720.0],
                    [400.0, 100.0, 720.0],
                    [400.0, 300.0, 720.0],
                    [200.0, 300.0, 720.0],
                ]),
                holes_mm: vec![],
                plane_normal: Some([0.0, 0.0, 1.0]),
                selection_tolerance_mm: 0.5,
            },
            LoadInput {
                id: "load_sway".to_string(),
                entity_type: "Edge".to_string(),
                label: Some("Dorongan Samping".to_string()),
                part_id: Some("top".to_string()),
                force_n: 120.0,
                direction_vector: [1.0, 0.0, 0.0],
                segment_mm: Some([[0.0, 0.0, 720.0], [0.0, 400.0, 720.0]]),
                polygon_mm: None,
                holes_mm: vec![],
                plane_normal: None,
                selection_tolerance_mm: 0.5,
            },
        ],
        gravity: Default::default(),
        mesh_options: MeshOptionsInput {
            min_element_size_mm: Some(12.0),
            max_element_size_mm: Some(18.0),
            min_thickness_layers: 2,
        },
        solver_options: SolverOptionsInput::default(),
        parts,
        joints,
        lifetime_options: Some(LifetimeOptionsInput {
            usage_mode: "cyclic".to_string(),
            cycles_per_day: 25.0,
            environment: "dry_ac".to_string(),
            horizon_years: 10.0,
        }),
    }
}

#[test]
fn rejects_unsupported_schema_and_unknown_fields() {
    let req = Request {
        schema_version: 2,
        job_id: "0".repeat(32),
        command: Command::MeasureBounds {
            points_mm: vec![[0.0; 3]],
        },
    };
    assert!(matches!(
        solve(&req),
        Outcome::Failed {
            error: sketchup_plugin_backend::JobError {
                code: "unsupported_schema",
                ..
            }
        }
    ));
    assert!(
        serde_json::from_str::<Command>(
            r#"{"operation":"measure_bounds","points_mm":[[1,2]],"other":true}"#
        )
        .is_err()
    );
}

#[test]
fn deserializes_legacy_v04_single_part_json_without_new_fields() {
    let legacy_json = r#"{
        "schema_version": 1,
        "job_id": "00000000000000000000000000000000",
        "command": {
            "operation": "analyze_stress",
            "geometry": {
                "vertices_mm": [[0,0,0],[10,0,0],[10,10,0],[0,10,0],[0,0,10],[10,0,10],[10,10,10],[0,10,10]],
                "triangles": [[0,2,1],[0,3,2],[4,5,6],[4,6,7],[0,1,5],[0,5,4],[2,3,7],[2,7,6],[0,4,7],[0,7,3],[1,2,6],[1,6,5]]
            },
            "material": {
                "id": "multipleks_20",
                "name": "Multipleks 20 mm",
                "elastic_modulus_mpa": 9858.0,
                "poisson_ratio": 0.35,
                "bending_strength_mpa": 35.0
            },
            "constraints": [{
                "id": "c1",
                "constraint_type": "fixed",
                "polygon_mm": [[0,0,0],[0,10,0],[0,10,10],[0,0,10]],
                "plane_normal": [-1,0,0]
            }],
            "loads": [{
                "id": "l1",
                "entity_type": "Edge",
                "force_n": 100.0,
                "direction_vector": [0,0,-1],
                "segment_mm": [[10,0,10],[10,10,10]]
            }]
        }
    }"#;
    let parsed: Request = serde_json::from_str(legacy_json).expect("legacy v0.4 JSON must parse");
    if let Command::AnalyzeStress(inp) = parsed.command {
        assert!(inp.parts.is_empty());
        assert!(inp.joints.is_empty());
        assert!(inp.lifetime_options.is_none());
        assert!(inp.constraints[0].part_id.is_none());
        assert!(inp.loads[0].part_id.is_none());
    } else {
        panic!("unexpected command variant");
    }
}

#[test]
fn reports_solver_status() {
    let req = dummy_request(Command::SolverStatus { solver_dir: None });
    match solve(&req) {
        Outcome::Succeeded {
            result: JobResult::SolverStatus(status),
        } => {
            assert!(status.available, "Expected Gmsh & CalculiX installed locally");
            assert_eq!(status.gmsh_version.as_deref(), Some("4.15.2"));
            assert_eq!(status.ccx_version.as_deref(), Some("2.24"));
        }
        other => panic!("Unexpected outcome: {other:?}"),
    }
}

#[test]
fn rejects_non_watertight_surface_mesh() {
    let mut input = cantilever_input(None);
    input.geometry.triangles.pop();
    let req = dummy_request(Command::AnalyzeStress(Box::new(input)));
    match solve(&req) {
        Outcome::Failed { error } => assert_eq!(error.code, "ERR_NON_WATERTIGHT_MESH"),
        other => panic!("Expected ERR_NON_WATERTIGHT_MESH, got {other:?}"),
    }
}

#[test]
fn rejects_missing_solver_dir() {
    let input = cantilever_input(Some(r"C:\nonexistent-stresstest-solver-dir".to_string()));
    let req = dummy_request(Command::AnalyzeStress(Box::new(input)));
    match solve(&req) {
        Outcome::Failed { error } => assert_eq!(error.code, "ERR_SOLVER_NOT_INSTALLED"),
        other => panic!("Expected ERR_SOLVER_NOT_INSTALLED, got {other:?}"),
    }
}

#[test]
fn rejects_invalid_material_and_unconstrained_support() {
    let mut bad_mat = cantilever_input(None);
    bad_mat.material.elastic_modulus_mpa = 0.0;
    match solve(&dummy_request(Command::AnalyzeStress(Box::new(bad_mat)))) {
        Outcome::Failed { error } => assert_eq!(error.code, "ERR_INVALID_SCHEMA"),
        other => panic!("Expected ERR_INVALID_SCHEMA, got {other:?}"),
    }

    let mut bad_sup = cantilever_input(None);
    bad_sup.constraints[0].polygon_mm = vec![
        [5000.0, 0.0, 0.0],
        [5000.0, 994.0, 0.0],
        [5000.0, 994.0, 20.0],
        [5000.0, 0.0, 20.0],
    ];
    match solve(&dummy_request(Command::AnalyzeStress(Box::new(bad_sup)))) {
        Outcome::Failed { error } => assert_eq!(error.code, "ERR_UNCONSTRAINED_RIGID_BODY"),
        other => panic!("Expected ERR_UNCONSTRAINED_RIGID_BODY, got {other:?}"),
    }
}

#[test]
fn verifies_analytical_tensile_bar_with_shifted_origin() {
    let offset = [2500.0, -800.0, 420.0];
    let input = AnalyzeStressInput {
        case_id: Some("TENSILE-BAR-100".to_string()),
        solver_dir: None,
        geometry: make_box_geometry(100.0, 10.0, 10.0, offset),
        material: MaterialInput {
            id: "test_iso".to_string(),
            name: "Test Bar".to_string(),
            elastic_modulus_mpa: 10_000.0,
            poisson_ratio: 0.0,
            bending_strength_mpa: 50.0,
            density_kg_m3: None,
            ..Default::default()
        },
        constraints: vec![ConstraintInput {
            id: "fix_x0".to_string(),
            constraint_type: "fixed".to_string(),
            label: None,
            part_id: None,
            polygon_mm: vec![
                [offset[0], offset[1], offset[2]],
                [offset[0], offset[1] + 10.0, offset[2]],
                [offset[0], offset[1] + 10.0, offset[2] + 10.0],
                [offset[0], offset[1], offset[2] + 10.0],
            ],
            holes_mm: vec![],
            plane_normal: [-1.0, 0.0, 0.0],
            selection_tolerance_mm: 0.5,
        }],
        loads: vec![LoadInput {
            id: "pull_x100".to_string(),
            entity_type: "Face".to_string(),
            label: None,
            part_id: None,
            force_n: 100.0,
            direction_vector: [1.0, 0.0, 0.0],
            segment_mm: None,
            polygon_mm: Some(vec![
                [offset[0] + 100.0, offset[1], offset[2]],
                [offset[0] + 100.0, offset[1] + 10.0, offset[2]],
                [offset[0] + 100.0, offset[1] + 10.0, offset[2] + 10.0],
                [offset[0] + 100.0, offset[1], offset[2] + 10.0],
            ]),
            holes_mm: vec![],
            plane_normal: Some([1.0, 0.0, 0.0]),
            selection_tolerance_mm: 0.5,
        }],
        gravity: Default::default(),
        mesh_options: MeshOptionsInput {
            min_element_size_mm: Some(4.0),
            max_element_size_mm: Some(6.0),
            min_thickness_layers: 2,
        },
        solver_options: SolverOptionsInput::default(),
        parts: vec![],
        joints: vec![],
        lifetime_options: None,
    };

    match solve(&dummy_request(Command::AnalyzeStress(Box::new(input)))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(res),
        } => {
            assert!(
                (res.summary.max_displacement_mm - 0.01).abs() < 0.0005,
                "max_disp={} expected ~0.01",
                res.summary.max_displacement_mm
            );
            assert!(
                (res.summary.max_von_mises_mpa - 1.0).abs() < 0.05,
                "max_vm={} expected ~1.0",
                res.summary.max_von_mises_mpa
            );
            assert!(res.equilibrium_check.valid);
            assert!((res.equilibrium_check.reaction_force_n[0] + 100.0).abs() < 0.5);
            let min_x = res
                .surface_mesh
                .vertices_undeformed_mm
                .iter()
                .map(|v| v[0])
                .fold(f64::INFINITY, f64::min);
            assert!((min_x - 2500.0).abs() < 0.01);
            assert_eq!(res.parts_summary.len(), 1);
            assert_eq!(
                res.surface_mesh.vertex_part_indices.len(),
                res.surface_mesh.vertex_count
            );
            assert!(res.surface_mesh.vertex_part_indices.iter().all(|&p| p == 0));
            assert_eq!(res.lifetime.label_required, "Estimasi umur pakai");
        }
        other => panic!("Expected tensile bar success, got {other:?}"),
    }
}

#[test]
fn verifies_cantilever_reference_board_within_inventor_tolerances() {
    let input = cantilever_input(None);
    let base_res = match solve(&dummy_request(Command::AnalyzeStress(Box::new(input)))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(res),
        } => {
            println!(
                "KASUS-01 (150N): nodes={}, elems={}, disp={:.4} mm, min_uz={:.4} mm, vm={:.5} MPa, sf={:.4}, RF={:?}, RM={:?}, err={:.4}%, time={} ms",
                res.solver_info.volume_nodes,
                res.solver_info.volume_elements,
                res.summary.max_displacement_mm,
                res.summary.min_displacement_z_mm,
                res.summary.max_von_mises_mpa,
                res.summary.min_safety_factor,
                res.equilibrium_check.reaction_force_n,
                res.equilibrium_check.reaction_moment_nm,
                res.equilibrium_check.force_error_percent,
                res.solver_info.runtime_ms
            );
            assert!(
                (17.9107..=19.7961).contains(&res.summary.max_displacement_mm),
                "max_displacement_mm={} outside tolerance [17.9107, 19.7961]",
                res.summary.max_displacement_mm
            );
            assert!(
                (2.76201..=3.37579).contains(&res.summary.max_von_mises_mpa),
                "max_von_mises_mpa={} outside tolerance [2.76201, 3.37579]",
                res.summary.max_von_mises_mpa
            );
            assert!(res.equilibrium_check.valid);
            assert!(res.equilibrium_check.force_error_percent < 1.0);
            assert_eq!(res.summary.status_aman, "AMAN");
            assert!(res.summary.min_safety_factor > 10.0);
            assert!(!res.surface_mesh.triangles.is_empty());
            assert_eq!(
                res.surface_mesh.vertices_undeformed_mm.len(),
                res.surface_mesh.displacements_mm.len()
            );
            assert_eq!(
                res.surface_mesh.triangles.len(),
                res.surface_mesh.triangle_scalars.von_mises_mpa.len()
            );
            assert_eq!(res.legend.color_bins, 24);
            assert!(res.fracture.critical_load_percent >= 100.0);
            assert!(res.fracture.crack_segments_mm.is_empty());
            res
        }
        other => panic!("Expected reference board success, got {other:?}"),
    };

    let mut doubled = cantilever_input(None);
    doubled.loads[0].force_n = 300.0;
    match solve(&dummy_request(Command::AnalyzeStress(Box::new(doubled)))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(res2),
        } => {
            println!(
                "KASUS-01 (300N): disp={:.4} mm, vm={:.5} MPa, sf={:.4}",
                res2.summary.max_displacement_mm,
                res2.summary.max_von_mises_mpa,
                res2.summary.min_safety_factor
            );
            assert!(
                (res2.summary.max_displacement_mm - 2.0 * base_res.summary.max_displacement_mm)
                    .abs()
                    < 0.05
            );
            assert!(
                (res2.summary.max_von_mises_mpa - 2.0 * base_res.summary.max_von_mises_mpa).abs()
                    < 0.02
            );
        }
        other => panic!("Expected 300N linearity success, got {other:?}"),
    }
}

#[test]
fn verifies_two_part_bonded_cantilever_tie_matches_analytical_beam() {
    let input = AnalyzeStressInput {
        case_id: Some("TWO-PART-TIE-BEAM".to_string()),
        solver_dir: None,
        geometry: SurfaceGeometryInput::default(),
        material: MaterialInput::default(),
        constraints: vec![ConstraintInput {
            id: "fix_root".to_string(),
            constraint_type: "fixed".to_string(),
            label: None,
            part_id: Some("seg_a".to_string()),
            polygon_mm: vec![
                [0.0, 0.0, 0.0],
                [0.0, 20.0, 0.0],
                [0.0, 20.0, 20.0],
                [0.0, 0.0, 20.0],
            ],
            holes_mm: vec![],
            plane_normal: [-1.0, 0.0, 0.0],
            selection_tolerance_mm: 0.5,
        }],
        loads: vec![LoadInput {
            id: "tip_load".to_string(),
            entity_type: "Edge".to_string(),
            label: None,
            part_id: Some("seg_b".to_string()),
            force_n: 100.0,
            direction_vector: [0.0, 0.0, -1.0],
            segment_mm: Some([[200.0, 0.0, 20.0], [200.0, 20.0, 20.0]]),
            polygon_mm: None,
            holes_mm: vec![],
            plane_normal: None,
            selection_tolerance_mm: 0.5,
        }],
        gravity: Default::default(),
        mesh_options: MeshOptionsInput {
            min_element_size_mm: Some(7.0),
            max_element_size_mm: Some(10.0),
            min_thickness_layers: 2,
        },
        solver_options: SolverOptionsInput::default(),
        parts: vec![
            AssemblyPartInput {
                id: "seg_a".to_string(),
                name: "Balok Pangkal".to_string(),
                geometry: make_box_geometry(100.0, 20.0, 20.0, [0.0, 0.0, 0.0]),
                material: MaterialInput {
                    id: "test_iso".to_string(),
                    name: "Isotropik 10 GPa".to_string(),
                    elastic_modulus_mpa: 10_000.0,
                    poisson_ratio: 0.30,
                    bending_strength_mpa: 50.0,
                    density_kg_m3: None,
                    ..Default::default()
                },
            },
            AssemblyPartInput {
                id: "seg_b".to_string(),
                name: "Balok Ujung".to_string(),
                geometry: make_box_geometry(100.0, 20.0, 20.0, [100.0, 0.0, 0.0]),
                material: MaterialInput {
                    id: "test_iso".to_string(),
                    name: "Isotropik 10 GPa".to_string(),
                    elastic_modulus_mpa: 10_000.0,
                    poisson_ratio: 0.30,
                    bending_strength_mpa: 50.0,
                    density_kg_m3: None,
                    ..Default::default()
                },
            },
        ],
        joints: vec![JointInput {
            id: "tie_mid".to_string(),
            part_a_id: "seg_a".to_string(),
            part_b_id: "seg_b".to_string(),
            mode: "bonded".to_string(),
            contact_points_mm: vec![[100.0, 10.0, 10.0]],
            contact_normal: Some([1.0, 0.0, 0.0]),
            area_mm2: Some(400.0),
            gap_mm: Some(0.0),
            tolerance_mm: 1.5,
        }],
        lifetime_options: None,
    };

    match solve(&dummy_request(Command::AnalyzeStress(Box::new(input)))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(res),
        } => {
            println!(
                "TWO-PART TIE: disp={:.4} mm, err={:.4}%, parts={}",
                res.summary.max_displacement_mm,
                res.equilibrium_check.force_error_percent,
                res.parts_summary.len()
            );
            // Analytical F*L^3/(3*E*I) = 100 * 200^3 / (3 * 10000 * (20*20^3/12)) = 2.0 mm
            assert!(
                (res.summary.max_displacement_mm - 2.0).abs() < 0.15,
                "max_displacement_mm={} expected ~2.0 mm",
                res.summary.max_displacement_mm
            );
            assert!(res.equilibrium_check.valid);
            assert!(res.equilibrium_check.force_error_percent < 1.0);
            assert_eq!(res.parts_summary.len(), 2);
            assert_eq!(res.parts_summary[0].id, "seg_a");
            assert_eq!(res.parts_summary[1].id, "seg_b");
        }
        other => panic!("Expected two-part tie success, got {other:?}"),
    }
}

#[test]
fn verifies_four_leg_table_bonded_vs_knockdown_and_mixed_materials() {
    let bonded_input = make_table_assembly("bonded", wood_material());
    let bonded_res = match solve(&dummy_request(Command::AnalyzeStress(Box::new(
        bonded_input,
    )))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(res),
        } => {
            println!(
                "TABLE-4LEG BONDED: nodes={}, elems={}, disp={:.4} mm, vm={:.4} MPa, err={:.4}%, safe_yr=[{:.1},{:.1}]",
                res.solver_info.volume_nodes,
                res.solver_info.volume_elements,
                res.summary.max_displacement_mm,
                res.summary.max_von_mises_mpa,
                res.equilibrium_check.force_error_percent,
                res.lifetime.estimated_safe_years_min,
                res.lifetime.estimated_safe_years_max
            );
            assert!(res.equilibrium_check.valid);
            assert!(res.equilibrium_check.force_error_percent < 1.0);
            assert_eq!(res.parts_summary.len(), 5);
            let unique_parts: BTreeSet<usize> =
                res.surface_mesh.vertex_part_indices.iter().copied().collect();
            assert_eq!(unique_parts.len(), 5);
            assert!(!res.lifetime.has_knockdown_penalty);
            res
        }
        other => panic!("Expected bonded table success, got {other:?}"),
    };

    let kd_input = make_table_assembly("knockdown", wood_material());
    let kd_res = match solve(&dummy_request(Command::AnalyzeStress(Box::new(kd_input)))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(res),
        } => {
            println!(
                "TABLE-4LEG KNOCKDOWN: nodes={}, elems={}, disp={:.4} mm, vm={:.4} MPa, err={:.4}%, safe_yr=[{:.1},{:.1}]",
                res.solver_info.volume_nodes,
                res.solver_info.volume_elements,
                res.summary.max_displacement_mm,
                res.summary.max_von_mises_mpa,
                res.equilibrium_check.force_error_percent,
                res.lifetime.estimated_safe_years_min,
                res.lifetime.estimated_safe_years_max
            );
            assert!(res.equilibrium_check.valid);
            assert!(res.equilibrium_check.force_error_percent < 1.0);
            assert_eq!(res.parts_summary.len(), 5);
            assert!(res.lifetime.has_knockdown_penalty);
            res
        }
        other => panic!("Expected knockdown table success, got {other:?}"),
    };

    assert!(
        kd_res.summary.max_displacement_mm >= bonded_res.summary.max_displacement_mm,
        "Expected knockdown disp ({}) >= bonded disp ({})",
        kd_res.summary.max_displacement_mm,
        bonded_res.summary.max_displacement_mm
    );
    assert!(
        kd_res.lifetime.estimated_safe_years_max <= bonded_res.lifetime.estimated_safe_years_max
    );

    // Mixed materials: wooden top + steel legs with bracket joints
    let mixed_input = make_table_assembly("bracket", steel_material());
    match solve(&dummy_request(Command::AnalyzeStress(Box::new(
        mixed_input,
    )))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(res),
        } => {
            assert!(res.equilibrium_check.valid);
            assert!(res.equilibrium_check.force_error_percent < 1.0);
            assert_eq!(res.parts_summary.len(), 5);
            assert_eq!(res.parts_summary[0].material_name, "Multipleks 20 mm");
            assert_eq!(res.parts_summary[1].material_name, "Besi Hollow Baja");
            assert!((res.parts_summary[1].safety_factor_limit_mpa - 250.0).abs() < 0.01);
        }
        other => panic!("Expected mixed material bracket table success, got {other:?}"),
    }
}

#[test]
fn rejects_disconnected_assembly_part() {
    let mut input = make_table_assembly("bonded", wood_material());
    // Remove joint for leg_br ("Kaki Belakang Kanan")
    input.joints.retain(|j| j.part_a_id != "leg_br");
    match solve(&dummy_request(Command::AnalyzeStress(Box::new(input)))) {
        Outcome::Failed { error } => {
            assert_eq!(error.code, "ERR_DISCONNECTED_ASSEMBLY");
            assert!(
                error.message.contains("Kaki Belakang Kanan"),
                "Expected part name in message: {}",
                error.message
            );
        }
        other => panic!("Expected ERR_DISCONNECTED_ASSEMBLY, got {other:?}"),
    }
}

#[test]
fn generates_critical_load_percent_and_crack_segments_when_sf_below_one() {
    let mut overloaded = cantilever_input(None);
    // 150 N -> ~3.12 MPa; 3000 N -> ~62.5 MPa (> 35 MPa limit => SF ~0.56)
    overloaded.loads[0].force_n = 3000.0;
    match solve(&dummy_request(Command::AnalyzeStress(Box::new(
        overloaded,
    )))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(res),
        } => {
            println!(
                "OVERLOADED CANTILEVER: vm={:.3} MPa, sf={:.3}, crit_load={:.1}%, fail_tris={}, cracks={}",
                res.summary.max_von_mises_mpa,
                res.summary.min_safety_factor,
                res.fracture.critical_load_percent,
                res.fracture.failure_zone_triangle_indices.len(),
                res.fracture.crack_segments_mm.len()
            );
            assert_eq!(res.summary.status_aman, "KRITIS");
            assert!(res.summary.min_safety_factor < 1.0);
            assert!(res.fracture.critical_load_percent < 100.0);
            assert!(res.fracture.critical_load_percent >= 1.0);
            assert!(res.fracture.available);
            assert!(res.fracture.is_illustrative);
            assert_eq!(res.fracture.label_required, "Ilustrasi retak");
            assert!(!res.fracture.failure_zone_triangle_indices.is_empty());
            assert!(!res.fracture.crack_segments_mm.is_empty());
            assert!(res.fracture.crack_segments_mm.len() <= 240);
            assert!(res.fracture.crack_origin_mm.is_some());
            assert!(res.fracture.crack_plane_normal.is_some());
            assert!(res.fracture.hinge_axis.is_some());
            assert!(res.fracture.detached_side_displacement_dir.is_some());
            for seg in &res.fracture.crack_segments_mm {
                assert!(seg.threshold_load_ratio >= 0.001 && seg.threshold_load_ratio < 1.0);
                assert_eq!(seg.part_index, 0);
                let dx = seg.end_mm[0] - seg.start_mm[0];
                let dy = seg.end_mm[1] - seg.start_mm[1];
                let dz = seg.end_mm[2] - seg.start_mm[2];
                assert!((dx * dx + dy * dy + dz * dz).sqrt() > 1e-4);
            }
            assert!(res.lifetime.timeline_points[0].crack_active);
        }
        other => panic!("Expected overloaded cantilever success, got {other:?}"),
    }
}

#[test]
fn caps_extreme_overload_deformation_scale_and_computes_split_axes() {
    let mut extreme = cantilever_input(None);
    extreme.loads[0].force_n = 50_000.0;
    match solve(&dummy_request(Command::AnalyzeStress(Box::new(extreme)))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(res),
        } => {
            assert_eq!(res.summary.status_aman, "KRITIS");
            assert!(res.summary.max_displacement_mm > 1000.0);
            assert!(res.fracture.is_large_deflection_capped);
            assert!(
                res.summary.recommended_deformation_scale < 0.2,
                "expected capped scale < 0.2, got {}",
                res.summary.recommended_deformation_scale
            );
            assert!(res.fracture.critical_load_percent < 10.0);
            assert!(res.fracture.critical_load_ratio < 0.1);
            let origin = res.fracture.crack_origin_mm.expect("crack_origin_mm required");
            let normal = res.fracture.crack_plane_normal.expect("crack_plane_normal required");
            let disp_dir = res
                .fracture
                .detached_side_displacement_dir
                .expect("disp_dir required");
            assert_eq!(res.fracture.fracture_style.as_deref(), Some("cantilever_snap"));
            assert_eq!(res.fracture.critical_part_index, Some(0));
            assert!(origin[0] < 400.0, "fracture should originate near clamp, got {:?}", origin);
            assert!(normal[0] > 0.7, "normal should point toward free +X end, got {:?}", normal);
            assert!(disp_dir[2] < -0.7, "disp_dir should point downward -Z, got {:?}", disp_dir);
        }
        other => panic!("Expected extreme overload success, got {other:?}"),
    }
}

#[test]
fn recomputes_lifetime_instantly_without_fea_solver() {
    let custom_mat = MaterialInput {
        id: "kustom_kayu_kamper".to_string(),
        name: "Kamper Oven Toko Bima".to_string(),
        elastic_modulus_mpa: 10_500.0,
        poisson_ratio: 0.35,
        bending_strength_mpa: 65.0,
        density_kg_m3: Some(620.0),
        category: Some("solid_wood".to_string()),
        k_def_sc1: Some(0.55),
        k_def_sc2: Some(0.75),
        ultimate_strength_mpa: Some(72.0),
        grain_direction: None,
        local_axes: None,
    };
    let dry_req = RecomputeLifetimeInput {
        material: custom_mat.clone(),
        min_safety_factor: 2.1,
        max_displacement_mm: 5.5,
        joints: vec![],
        lifetime_options: Some(LifetimeOptionsInput {
            usage_mode: "cyclic".to_string(),
            cycles_per_day: 25.0,
            environment: "dry_ac".to_string(),
            horizon_years: 10.0,
        }),
    };
    let humid_req = RecomputeLifetimeInput {
        lifetime_options: Some(LifetimeOptionsInput {
            usage_mode: "cyclic".to_string(),
            cycles_per_day: 25.0,
            environment: "humid_normal".to_string(),
            horizon_years: 10.0,
        }),
        ..dry_req.clone()
    };

    let dry_res = match solve(&dummy_request(Command::RecomputeLifetime(Box::new(dry_req)))) {
        Outcome::Succeeded {
            result: JobResult::Lifetime(l),
        } => l,
        other => panic!("Expected dry lifetime success: {other:?}"),
    };
    let humid_res = match solve(&dummy_request(Command::RecomputeLifetime(Box::new(humid_req)))) {
        Outcome::Succeeded {
            result: JobResult::Lifetime(l),
        } => l,
        other => panic!("Expected humid lifetime success: {other:?}"),
    };
    assert_eq!(dry_res.label_required, "Estimasi umur pakai");
    assert!(humid_res.creep_deflection_factor_at_horizon > dry_res.creep_deflection_factor_at_horizon);
    assert!(humid_res.estimated_safe_years_min <= dry_res.estimated_safe_years_min);
}

#[test]
fn verifies_lifetime_consistency_via_full_solver() {
    let mut dry_high_load = cantilever_input(None);
    dry_high_load.loads[0].force_n = 750.0; // SF ~ 2.2
    dry_high_load.lifetime_options = Some(LifetimeOptionsInput {
        usage_mode: "cyclic".to_string(),
        cycles_per_day: 25.0,
        environment: "dry_ac".to_string(),
        horizon_years: 10.0,
    });

    let mut humid_high_load = dry_high_load.clone();
    humid_high_load.lifetime_options = Some(LifetimeOptionsInput {
        usage_mode: "cyclic".to_string(),
        cycles_per_day: 25.0,
        environment: "humid_normal".to_string(),
        horizon_years: 10.0,
    });

    let mut dry_low_load = dry_high_load.clone();
    dry_low_load.loads[0].force_n = 150.0; // SF ~ 11.2

    let res_dry = match solve(&dummy_request(Command::AnalyzeStress(Box::new(
        dry_high_load,
    )))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(r),
        } => r,
        other => panic!("Expected dry_high_load success: {other:?}"),
    };
    let res_humid = match solve(&dummy_request(Command::AnalyzeStress(Box::new(
        humid_high_load,
    )))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(r),
        } => r,
        other => panic!("Expected humid_high_load success: {other:?}"),
    };
    let res_low = match solve(&dummy_request(Command::AnalyzeStress(Box::new(
        dry_low_load,
    )))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(r),
        } => r,
        other => panic!("Expected dry_low_load success: {other:?}"),
    };

    assert_eq!(res_dry.lifetime.label_required, "Estimasi umur pakai");
    assert_eq!(
        res_dry
            .lifetime
            .timeline_points
            .iter()
            .map(|p| p.label.as_str())
            .collect::<Vec<_>>(),
        vec![
            "Hari ke-1",
            "6 Bulan",
            "1 Tahun",
            "2 Tahun",
            "5 Tahun",
            "10 Tahun"
        ]
    );
    assert!(
        res_humid.lifetime.creep_deflection_factor_at_horizon
            >= res_dry.lifetime.creep_deflection_factor_at_horizon
    );
    assert!(
        res_humid.lifetime.damage_at_horizon_percent >= res_dry.lifetime.damage_at_horizon_percent
    );
    assert!(
        res_dry.lifetime.estimated_safe_years_max < res_low.lifetime.estimated_safe_years_min,
        "high load ({}) should have shorter life than low load ({})",
        res_dry.lifetime.estimated_safe_years_max,
        res_low.lifetime.estimated_safe_years_min
    );
    assert!(res_dry.lifetime.estimated_safe_cycles < res_low.lifetime.estimated_safe_cycles);

    // Steel bar in humid_normal -> creep deflection factor stays 1.0
    let mut steel_inp = cantilever_input(None);
    steel_inp.material = steel_material();
    steel_inp.loads[0].force_n = 5000.0;
    steel_inp.lifetime_options = Some(LifetimeOptionsInput {
        usage_mode: "cyclic".to_string(),
        cycles_per_day: 25.0,
        environment: "humid_normal".to_string(),
        horizon_years: 10.0,
    });
    match solve(&dummy_request(Command::AnalyzeStress(Box::new(steel_inp)))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(r),
        } => {
            assert!((r.lifetime.creep_deflection_factor_at_horizon - 1.0).abs() < 1e-6);
        }
        other => panic!("Expected steel success: {other:?}"),
    }
}

fn make_board_edge_constraint(id: &str, edge: &str, lx: f64, ly: f64, lz: f64) -> ConstraintInput {
    let (polygon_mm, plane_normal) = match edge {
        "left" => (
            vec![[0.0, 0.0, 0.0], [0.0, ly, 0.0], [0.0, ly, lz], [0.0, 0.0, lz]],
            [-1.0, 0.0, 0.0],
        ),
        "right" => (
            vec![[lx, 0.0, 0.0], [lx, ly, 0.0], [lx, ly, lz], [lx, 0.0, lz]],
            [1.0, 0.0, 0.0],
        ),
        "front" => (
            vec![[0.0, 0.0, 0.0], [lx, 0.0, 0.0], [lx, 0.0, lz], [0.0, 0.0, lz]],
            [0.0, -1.0, 0.0],
        ),
        "back" => (
            vec![[0.0, ly, 0.0], [lx, ly, 0.0], [lx, ly, lz], [0.0, ly, lz]],
            [0.0, 1.0, 0.0],
        ),
        _ => panic!("unknown edge {edge}"),
    };
    ConstraintInput {
        id: id.to_string(),
        constraint_type: "fixed".to_string(),
        label: Some(edge.to_string()),
        part_id: None,
        polygon_mm,
        holes_mm: vec![],
        plane_normal,
        selection_tolerance_mm: 0.5,
    }
}

fn make_board_top_face_load_input(edges: &[&str], force_n: f64) -> AnalyzeStressInput {
    let (lx, ly, lz) = (1381.0, 994.0, 20.0);
    let constraints = edges
        .iter()
        .enumerate()
        .map(|(i, e)| make_board_edge_constraint(&format!("fix_{i}"), e, lx, ly, lz))
        .collect();
    AnalyzeStressInput {
        case_id: Some(format!("BOARD-{}-EDGES", edges.len())),
        solver_dir: None,
        geometry: make_box_geometry(lx, ly, lz, [0.0, 0.0, 0.0]),
        material: wood_material(),
        constraints,
        loads: vec![LoadInput {
            id: "top_face_load".to_string(),
            entity_type: "Face".to_string(),
            label: Some("Bidang Atas".to_string()),
            part_id: None,
            force_n,
            direction_vector: [0.0, 0.0, -1.0],
            segment_mm: None,
            polygon_mm: Some(vec![
                [0.0, 0.0, lz],
                [lx, 0.0, lz],
                [lx, ly, lz],
                [0.0, ly, lz],
            ]),
            holes_mm: vec![],
            plane_normal: Some([0.0, 0.0, 1.0]),
            selection_tolerance_mm: 0.5,
        }],
        gravity: Default::default(),
        mesh_options: MeshOptionsInput::default(),
        solver_options: SolverOptionsInput::default(),
        parts: vec![],
        joints: vec![],
        lifetime_options: None,
    }
}

#[test]
fn verifies_four_sided_clamped_plate_equilibrium_and_center_vfold() {
    // Case A: 1000 kg (9806.65 N) on 4-sided clamped 1381 x 994 x 20 mm plate
    let input_1t = make_board_top_face_load_input(&["left", "right", "front", "back"], 9806.65);
    match solve(&dummy_request(Command::AnalyzeStress(Box::new(input_1t)))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(res),
        } => {
            println!(
                "4-SIDED (1000 kg): disp={:.4} mm, vm={:.3} MPa, sf={:.3}, err={:.5}%, RF={:?}",
                res.summary.max_displacement_mm,
                res.summary.max_von_mises_mpa,
                res.summary.min_safety_factor,
                res.equilibrium_check.force_error_percent,
                res.equilibrium_check.reaction_force_n
            );
            assert!(res.equilibrium_check.valid);
            assert!(
                res.equilibrium_check.force_error_percent < 0.1,
                "expected force_error_percent < 0.1%, got {}",
                res.equilibrium_check.force_error_percent
            );
            assert!(
                (1.5..=4.5).contains(&res.summary.max_displacement_mm),
                "4-sided clamped plate disp {} out of analytical bracket [1.5, 4.5] mm",
                res.summary.max_displacement_mm
            );
        }
        other => panic!("Expected 4-sided 1000kg success, got {other:?}"),
    }

    // Case B: 50000 kg (490332.5 N) overload -> center_vfold splitting lengthwise along X (normal along Y)
    let input_50t = make_board_top_face_load_input(&["left", "right", "front", "back"], 490_332.5);
    match solve(&dummy_request(Command::AnalyzeStress(Box::new(input_50t)))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(res),
        } => {
            println!(
                "4-SIDED (50000 kg): style={:?}, origin={:?}, normal={:?}, pivots={:?}/{:?}, err={:.5}%",
                res.fracture.fracture_style,
                res.fracture.crack_origin_mm,
                res.fracture.crack_plane_normal,
                res.fracture.pivot_neg_mm,
                res.fracture.pivot_pos_mm,
                res.equilibrium_check.force_error_percent
            );
            assert!(res.equilibrium_check.valid);
            assert!(res.equilibrium_check.force_error_percent < 0.1);
            assert_eq!(res.summary.status_aman, "KRITIS");
            assert_eq!(res.fracture.fracture_style.as_deref(), Some("center_vfold"));
            let origin = res.fracture.crack_origin_mm.expect("origin");
            let normal = res.fracture.crack_plane_normal.expect("normal");
            assert!(normal[1].abs() > 0.85, "expected split normal along Y, got {:?}", normal);
            assert!((420.0..=575.0).contains(&origin[1]), "expected center Y near 497, got {:?}", origin);
            assert!(res.fracture.pivot_neg_mm.is_some());
            assert!(res.fracture.pivot_pos_mm.is_some());
            let valley_hits = res
                .fracture
                .crack_segments_mm
                .iter()
                .filter(|seg| {
                    let mid_y = 0.5 * (seg.start_mm[1] + seg.end_mm[1]);
                    (mid_y - 497.0).abs() < 120.0
                })
                .count();
            assert!(valley_hits >= 10, "expected >=10 center valley cracks, got {valley_hits}");
        }
        other => panic!("Expected 4-sided overload success, got {other:?}"),
    }
}

#[test]
fn verifies_three_sided_clamped_plate_splits_down_center_valley() {
    let input = make_board_top_face_load_input(&["left", "front", "back"], 490_332.5);
    match solve(&dummy_request(Command::AnalyzeStress(Box::new(input)))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(res),
        } => {
            println!(
                "3-SIDED (50000 kg): style={:?}, origin={:?}, normal={:?}, pivots={:?}/{:?}, err={:.5}%",
                res.fracture.fracture_style,
                res.fracture.crack_origin_mm,
                res.fracture.crack_plane_normal,
                res.fracture.pivot_neg_mm,
                res.fracture.pivot_pos_mm,
                res.equilibrium_check.force_error_percent
            );
            assert!(res.equilibrium_check.valid);
            assert!(res.equilibrium_check.force_error_percent < 0.1);
            assert_eq!(res.fracture.fracture_style.as_deref(), Some("center_vfold"));
            let origin = res.fracture.crack_origin_mm.expect("origin");
            let normal = res.fracture.crack_plane_normal.expect("normal");
            let pneg = res.fracture.pivot_neg_mm.expect("pivot_neg");
            let ppos = res.fracture.pivot_pos_mm.expect("pivot_pos");
            assert!(normal[1].abs() > 0.85, "expected split normal along Y, got {:?}", normal);
            assert!((420.0..=575.0).contains(&origin[1]), "expected center Y near 497, got {:?}", origin);
            assert!(pneg[1] < 60.0, "expected pivot_neg near Y=0, got {:?}", pneg);
            assert!(ppos[1] > 930.0, "expected pivot_pos near Y=994, got {:?}", ppos);
            let valley_hits = res
                .fracture
                .crack_segments_mm
                .iter()
                .filter(|seg| {
                    let mid_x = 0.5 * (seg.start_mm[0] + seg.end_mm[0]);
                    let mid_y = 0.5 * (seg.start_mm[1] + seg.end_mm[1]);
                    (mid_y - 497.0).abs() < 120.0 && mid_x > 80.0
                })
                .count();
            assert!(valley_hits >= 10, "expected >=10 interior center valley cracks, got {valley_hits}");
        }
        other => panic!("Expected 3-sided plate success, got {other:?}"),
    }
}

#[test]
fn verifies_two_sided_bridge_plate_splits_across_midspan() {
    let input = make_board_top_face_load_input(&["left", "right"], 150_000.0);
    match solve(&dummy_request(Command::AnalyzeStress(Box::new(input)))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(res),
        } => {
            println!(
                "2-SIDED BRIDGE: style={:?}, origin={:?}, normal={:?}, err={:.5}%",
                res.fracture.fracture_style,
                res.fracture.crack_origin_mm,
                res.fracture.crack_plane_normal,
                res.equilibrium_check.force_error_percent
            );
            assert!(res.equilibrium_check.valid);
            assert!(res.equilibrium_check.force_error_percent < 0.1);
            assert_eq!(res.fracture.fracture_style.as_deref(), Some("center_vfold"));
            let origin = res.fracture.crack_origin_mm.expect("origin");
            let normal = res.fracture.crack_plane_normal.expect("normal");
            assert!(normal[0].abs() > 0.85, "expected split normal along X, got {:?}", normal);
            assert!((600.0..=780.0).contains(&origin[0]), "expected midspan X near 690.5, got {:?}", origin);
        }
        other => panic!("Expected 2-sided bridge success, got {other:?}"),
    }
}

#[test]
fn rejects_load_applied_directly_on_fixed_support() {
    let (lx, ly, lz) = (400.0, 200.0, 20.0);
    let input = AnalyzeStressInput {
        case_id: Some("LOAD-ON-FIXED".to_string()),
        solver_dir: None,
        geometry: make_box_geometry(lx, ly, lz, [0.0, 0.0, 0.0]),
        material: wood_material(),
        constraints: vec![make_board_edge_constraint("fix_left", "left", lx, ly, lz)],
        loads: vec![LoadInput {
            id: "load_same_face".to_string(),
            entity_type: "Face".to_string(),
            label: Some("Sisi Terkunci".to_string()),
            part_id: None,
            force_n: 500.0,
            direction_vector: [0.0, 0.0, -1.0],
            segment_mm: None,
            polygon_mm: Some(vec![[0.0, 0.0, 0.0], [0.0, ly, 0.0], [0.0, ly, lz], [0.0, 0.0, lz]]),
            holes_mm: vec![],
            plane_normal: Some([-1.0, 0.0, 0.0]),
            selection_tolerance_mm: 0.5,
        }],
        gravity: Default::default(),
        mesh_options: MeshOptionsInput::default(),
        solver_options: SolverOptionsInput::default(),
        parts: vec![],
        joints: vec![],
        lifetime_options: None,
    };
    match solve(&dummy_request(Command::AnalyzeStress(Box::new(input)))) {
        Outcome::Failed { error } => assert_eq!(error.code, "ERR_LOAD_ON_FIXED_SUPPORT"),
        other => panic!("Expected ERR_LOAD_ON_FIXED_SUPPORT, got {other:?}"),
    }
}

fn make_holed_notched_frame_geometry() -> SurfaceGeometryInput {
    // Frame outer [0..30] x [0..450] x [0..620] with through-hole [50..400] x [50..570]
    // and collinear sliver triangle [0, 16, 4] on x=0 plus small 3 mm notch step vertex edge.
    let vertices_mm = vec![
        [0.0, 0.0, 0.0],     // 0
        [30.0, 0.0, 0.0],    // 1
        [30.0, 450.0, 0.0],  // 2
        [0.0, 450.0, 0.0],   // 3
        [0.0, 0.0, 620.0],   // 4
        [30.0, 0.0, 620.0],  // 5
        [30.0, 450.0, 620.0],// 6
        [0.0, 450.0, 620.0], // 7
        [0.0, 50.0, 50.0],   // 8
        [30.0, 50.0, 50.0],  // 9
        [30.0, 400.0, 50.0], // 10
        [0.0, 400.0, 50.0],  // 11
        [0.0, 50.0, 570.0],  // 12
        [30.0, 50.0, 570.0], // 13
        [30.0, 400.0, 570.0],// 14
        [0.0, 400.0, 570.0], // 15
        [0.0, 0.0, 310.0],   // 16 collinear midpoint on x=0,y=0 edge
    ];
    let triangles = vec![
        // Bottom z=0 (-Z)
        [0, 3, 2], [0, 2, 1],
        // Top z=620 (+Z)
        [4, 5, 6], [4, 6, 7],
        // Back y=450 (+Y)
        [2, 3, 7], [2, 7, 6],
        // Front y=0 (-Y) split at z=310 (v16)
        [0, 1, 5], [0, 5, 16], [16, 5, 4],
        // Inner hole bottom z=50 (+Z)
        [8, 9, 10], [8, 10, 11],
        // Inner hole front y=50 (+Y)
        [9, 8, 12], [9, 12, 13],
        // Inner hole top z=570 (-Z)
        [13, 12, 15], [13, 15, 14],
        // Inner hole back y=400 (-Y)
        [10, 14, 15], [10, 15, 11],
        // Right holed face x=30 (+X)
        [1, 2, 10], [1, 10, 9],
        [2, 6, 14], [2, 14, 10],
        [6, 5, 13], [6, 13, 14],
        [5, 1, 9], [5, 9, 13],
        // Left holed face x=0 (-X) + injected zero-height collinear sliver [0, 16, 4]
        [0, 8, 11], [0, 11, 3],
        [3, 11, 15], [3, 15, 7],
        [7, 15, 12], [7, 12, 4],
        [4, 12, 8], [4, 8, 0],
        [0, 16, 4],
    ];
    SurfaceGeometryInput {
        vertices_mm,
        triangles,
        part_name: Some("kaki-kanan-bolong".to_string()),
    }
}

#[test]
fn verifies_holed_frame_with_slivers_solves_and_weakens_vs_solid() {
    let mut mat = wood_material();
    mat.id = "kayu_kamper".to_string();
    mat.name = "Kayu Kamper".to_string();
    mat.elastic_modulus_mpa = 13200.0;
    mat.bending_strength_mpa = 85.0;

    let constraint = ConstraintInput {
        id: "fix_bottom".to_string(),
        constraint_type: "fixed".to_string(),
        label: Some("Alas Kaki".to_string()),
        part_id: None,
        polygon_mm: vec![[0.0, 0.0, 0.0], [30.0, 0.0, 0.0], [30.0, 450.0, 0.0], [0.0, 450.0, 0.0]],
        holes_mm: vec![],
        plane_normal: [0.0, 0.0, -1.0],
        selection_tolerance_mm: 0.5,
    };
    let load = LoadInput {
        id: "top_push".to_string(),
        entity_type: "Face".to_string(),
        label: Some("Sisi Atas".to_string()),
        part_id: None,
        force_n: 5000.0,
        direction_vector: [1.0, 0.0, -0.5],
        segment_mm: None,
        polygon_mm: Some(vec![[0.0, 0.0, 620.0], [30.0, 0.0, 620.0], [30.0, 450.0, 620.0], [0.0, 450.0, 620.0]]),
        holes_mm: vec![],
        plane_normal: Some([0.0, 0.0, 1.0]),
        selection_tolerance_mm: 0.5,
    };

    let holed_inp = AnalyzeStressInput {
        case_id: Some("HOLED-FRAME-SLIVER".to_string()),
        solver_dir: None,
        geometry: make_holed_notched_frame_geometry(),
        material: mat.clone(),
        constraints: vec![constraint.clone()],
        loads: vec![load.clone()],
        gravity: Default::default(),
        mesh_options: MeshOptionsInput::default(),
        solver_options: SolverOptionsInput::default(),
        parts: vec![],
        joints: vec![],
        lifetime_options: None,
    };

    let holed_res = match solve(&dummy_request(Command::AnalyzeStress(Box::new(holed_inp)))) {
        Outcome::Succeeded { result: JobResult::StressAnalysis(r) } => r,
        other => panic!("Expected holed frame with slivers to heal & solve, got {other:?}"),
    };

    let solid_inp = AnalyzeStressInput {
        case_id: Some("SOLID-FRAME-REF".to_string()),
        solver_dir: None,
        geometry: make_box_geometry(30.0, 450.0, 620.0, [0.0, 0.0, 0.0]),
        material: mat,
        constraints: vec![constraint],
        loads: vec![load],
        gravity: Default::default(),
        mesh_options: MeshOptionsInput::default(),
        solver_options: SolverOptionsInput::default(),
        parts: vec![],
        joints: vec![],
        lifetime_options: None,
    };

    let solid_res = match solve(&dummy_request(Command::AnalyzeStress(Box::new(solid_inp)))) {
        Outcome::Succeeded { result: JobResult::StressAnalysis(r) } => r,
        other => panic!("Expected solid reference frame to solve, got {other:?}"),
    };

    println!(
        "HOLED vs SOLID: holed(disp={:.4}mm, vm={:.2}MPa, p98={:?}, err={:.4}%) vs solid(disp={:.4}mm, vm={:.2}MPa)",
        holed_res.summary.max_displacement_mm,
        holed_res.summary.max_von_mises_mpa,
        holed_res.summary.nominal_p98_von_mises_mpa,
        holed_res.equilibrium_check.force_error_percent,
        solid_res.summary.max_displacement_mm,
        solid_res.summary.max_von_mises_mpa,
    );
    assert!(holed_res.equilibrium_check.valid);
    assert!(holed_res.equilibrium_check.force_error_percent < 0.2);
    assert!(
        holed_res.summary.max_displacement_mm > solid_res.summary.max_displacement_mm * 1.15,
        "Holed frame must flex noticeably more than solid frame: {} vs {}",
        holed_res.summary.max_displacement_mm,
        solid_res.summary.max_displacement_mm
    );
    assert!(holed_res.summary.nominal_p98_von_mises_mpa.is_some());
    assert!(holed_res.summary.nominal_safety_factor.is_some());
    assert!(
        holed_res.summary.nominal_p98_von_mises_mpa.unwrap()
            <= holed_res.summary.max_von_mises_mpa + 1e-3
    );
}

#[test]
fn verifies_solid_wood_orthotropic_grain_parallel_vs_cross_grain() {
    let mut jati = MaterialInput {
        id: "kayu_jati".to_string(),
        name: "Kayu Jati (Teak)".to_string(),
        elastic_modulus_mpa: 12000.0,
        poisson_ratio: 0.35,
        bending_strength_mpa: 90.0,
        density_kg_m3: Some(650.0),
        category: Some("solid_wood".to_string()),
        grain_direction: Some("x".to_string()),
        ..Default::default()
    };

    let make_cant = |m: MaterialInput| AnalyzeStressInput {
        case_id: Some("WOOD-GRAIN-TEST".to_string()),
        solver_dir: None,
        geometry: make_box_geometry(400.0, 200.0, 20.0, [0.0, 0.0, 0.0]),
        material: m,
        constraints: vec![make_board_edge_constraint("fix_x0", "left", 400.0, 200.0, 20.0)],
        loads: vec![LoadInput {
            id: "tip".to_string(),
            entity_type: "Edge".to_string(),
            label: None,
            part_id: None,
            force_n: 500.0,
            direction_vector: [0.0, 0.0, -1.0],
            segment_mm: Some([[400.0, 0.0, 20.0], [400.0, 200.0, 20.0]]),
            polygon_mm: None,
            holes_mm: vec![],
            plane_normal: None,
            selection_tolerance_mm: 0.5,
        }],
        gravity: Default::default(),
        mesh_options: MeshOptionsInput::default(),
        solver_options: SolverOptionsInput::default(),
        parts: vec![],
        joints: vec![],
        lifetime_options: None,
    };

    let parallel = match solve(&dummy_request(Command::AnalyzeStress(Box::new(make_cant(jati.clone()))))) {
        Outcome::Succeeded { result: JobResult::StressAnalysis(r) } => r,
        other => panic!("Expected parallel wood grain solve success, got {other:?}"),
    };

    jati.grain_direction = Some("y".to_string());
    let cross = match solve(&dummy_request(Command::AnalyzeStress(Box::new(make_cant(jati))))) {
        Outcome::Succeeded { result: JobResult::StressAnalysis(r) } => r,
        other => panic!("Expected cross wood grain solve success, got {other:?}"),
    };

    println!(
        "WOOD GRAIN: parallel(axis={:?}, disp={:.4}mm, sf={:.3}, err={:.4}%) vs cross(axis={:?}, disp={:.4}mm, sf={:.3}, err={:.4}%)",
        parallel.parts_summary[0].grain_axis_used,
        parallel.summary.max_displacement_mm,
        parallel.summary.min_safety_factor,
        parallel.equilibrium_check.force_error_percent,
        cross.parts_summary[0].grain_axis_used,
        cross.summary.max_displacement_mm,
        cross.summary.min_safety_factor,
        cross.equilibrium_check.force_error_percent,
    );
    assert_eq!(parallel.parts_summary[0].grain_axis_used.as_deref(), Some("Sumbu X"));
    assert_eq!(cross.parts_summary[0].grain_axis_used.as_deref(), Some("Sumbu Y"));
    assert!(parallel.equilibrium_check.force_error_percent < 0.1);
    assert!(cross.equilibrium_check.force_error_percent < 0.1);
    assert!(
        cross.summary.max_displacement_mm > parallel.summary.max_displacement_mm * 5.0,
        "Cross-grain must deflect >5x more than along-grain: {} vs {}",
        cross.summary.max_displacement_mm,
        parallel.summary.max_displacement_mm
    );
    assert!(
        cross.summary.min_safety_factor < parallel.summary.min_safety_factor * 0.3,
        "Cross-grain safety factor must drop sharply (<30% of along-grain): {} vs {}",
        cross.summary.min_safety_factor,
        parallel.summary.min_safety_factor
    );
}

fn make_curved_dowel_bevel_chair_geometry() -> SurfaceGeometryInput {
    let cx = 250.0_f64;
    let cy = 300.0_f64;
    let r_in = 3.5_f64; // 7mm dowel hole
    let r_out = 250.0_f64;
    let n = 24usize;
    let z0 = 0.0_f64;
    let z1 = 19.6_f64;
    let z2 = 20.0_f64; // 0.4mm thin chamfer lip

    let mut vertices_mm = Vec::with_capacity(n * 4);
    for i in 0..n {
        let ang = 2.0 * std::f64::consts::PI * (i as f64) / (n as f64);
        let (s, c) = ang.sin_cos();
        vertices_mm.push([cx + r_out * c, cy + r_out * s, z0]); // 0..n: outer bottom
    }
    for i in 0..n {
        let ang = 2.0 * std::f64::consts::PI * (i as f64) / (n as f64);
        let (s, c) = ang.sin_cos();
        vertices_mm.push([cx + r_out * c, cy + r_out * s, z1]); // n..2n: outer chamfer base
    }
    for i in 0..n {
        let ang = 2.0 * std::f64::consts::PI * (i as f64) / (n as f64);
        let (s, c) = ang.sin_cos();
        vertices_mm.push([cx + (r_out - 0.4) * c, cy + (r_out - 0.4) * s, z2]); // 2n..3n: top outer
    }
    for i in 0..n {
        let ang = 2.0 * std::f64::consts::PI * (i as f64) / (n as f64);
        let (s, c) = ang.sin_cos();
        vertices_mm.push([cx + r_in * c, cy + r_in * s, z0]); // 3n..4n: inner bottom
    }
    for i in 0..n {
        let ang = 2.0 * std::f64::consts::PI * (i as f64) / (n as f64);
        let (s, c) = ang.sin_cos();
        vertices_mm.push([cx + r_in * c, cy + r_in * s, z2]); // 4n..5n: inner top
    }

    let mut triangles = Vec::new();
    for i in 0..n {
        let j = (i + 1) % n;
        let ob0 = i;
        let ob1 = j;
        let om0 = n + i;
        let om1 = n + j;
        let ot0 = 2 * n + i;
        let ot1 = 2 * n + j;
        let ib0 = 3 * n + i;
        let ib1 = 3 * n + j;
        let it0 = 4 * n + i;
        let it1 = 4 * n + j;

        // Top z=20 (+Z)
        triangles.push([ot0, ot1, it1]);
        triangles.push([ot0, it1, it0]);
        // Chamfer strip z=19.6..20.0
        triangles.push([om0, om1, ot1]);
        triangles.push([om0, ot1, ot0]);
        // Bottom z=0 (-Z)
        triangles.push([ob0, ib1, ob1]);
        triangles.push([ob0, ib0, ib1]);
        // Outer wall z=0..19.6
        triangles.push([ob0, ob1, om1]);
        triangles.push([ob0, om1, om0]);
        // Inner dowel hole wall (normals inward toward hole axis)
        triangles.push([ib0, it1, ib1]);
        triangles.push([ib0, it0, it1]);
    }

    SurfaceGeometryInput {
        vertices_mm,
        triangles,
        part_name: Some("kursi-dowel-melengkung".to_string()),
    }
}

#[test]
fn verifies_curved_dowel_holed_chair_part_meshes_and_solves_fast() {
    let inp = AnalyzeStressInput {
        case_id: Some("CURVED-DOWEL-BEVEL-CHAIR".to_string()),
        solver_dir: None,
        geometry: make_curved_dowel_bevel_chair_geometry(),
        material: MaterialInput {
            id: "multipleks_20".to_string(),
            name: "Multipleks 20 mm".to_string(),
            elastic_modulus_mpa: 9858.0,
            poisson_ratio: 0.35,
            bending_strength_mpa: 35.0,
            density_kg_m3: Some(680.0),
            ..Default::default()
        },
        constraints: vec![ConstraintInput {
            id: "fix_left_bottom".to_string(),
            constraint_type: "fixed".to_string(),
            label: Some("Tumpuan Bawah Kiri".to_string()),
            part_id: None,
            polygon_mm: vec![[0.0, 0.0, 0.0], [180.0, 0.0, 0.0], [180.0, 600.0, 0.0], [0.0, 600.0, 0.0]],
            holes_mm: vec![],
            plane_normal: [0.0, 0.0, -1.0],
            selection_tolerance_mm: 0.5,
        }],
        loads: vec![LoadInput {
            id: "load_right_top".to_string(),
            entity_type: "Face".to_string(),
            label: Some("Beban Atas Kanan".to_string()),
            part_id: None,
            force_n: 1200.0,
            direction_vector: [0.0, 0.0, -1.0],
            segment_mm: None,
            polygon_mm: Some(vec![[320.0, 0.0, 20.0], [500.0, 0.0, 20.0], [500.0, 600.0, 20.0], [320.0, 600.0, 20.0]]),
            holes_mm: vec![],
            plane_normal: Some([0.0, 0.0, 1.0]),
            selection_tolerance_mm: 0.5,
        }],
        gravity: Default::default(),
        mesh_options: MeshOptionsInput::default(),
        solver_options: SolverOptionsInput::default(),
        parts: vec![],
        joints: vec![],
        lifetime_options: None,
    };

    let res = match solve(&dummy_request(Command::AnalyzeStress(Box::new(inp)))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(r),
        } => r,
        other => panic!("Expected curved dowel beveled chair part to mesh and solve, got {other:?}"),
    };
    println!(
        "CURVED DOWEL BEVEL: runtime_ms={}, nodes={}, elems={}, disp={:.4}mm, vm={:.2}MPa, err={:.4}%",
        res.solver_info.runtime_ms,
        res.solver_info.volume_nodes,
        res.solver_info.volume_elements,
        res.summary.max_displacement_mm,
        res.summary.max_von_mises_mpa,
        res.equilibrium_check.force_error_percent,
    );
    assert!(res.equilibrium_check.valid);
    assert!(
        res.equilibrium_check.force_error_percent < 0.5,
        "force_error_percent={} >= 0.5%",
        res.equilibrium_check.force_error_percent
    );
    assert!(
        res.solver_info.runtime_ms < 25_000,
        "Expected curved dowel bevel part to mesh & solve in <25s, took {} ms",
        res.solver_info.runtime_ms
    );
}

#[test]
fn verifies_floor_level_shelf_near_small_supports_maintains_exact_equilibrium() {
    let parts = vec![
        AssemblyPartInput {
            id: "leg_l".to_string(),
            name: "Kaki Kiri".to_string(),
            geometry: make_box_geometry(36.0, 460.0, 600.0, [0.0, 0.0, 0.0]),
            material: wood_material(),
        },
        AssemblyPartInput {
            id: "leg_r".to_string(),
            name: "Kaki Kanan".to_string(),
            geometry: make_box_geometry(36.0, 460.0, 600.0, [536.0, 0.0, 0.0]),
            material: wood_material(),
        },
        AssemblyPartInput {
            id: "low_shelf".to_string(),
            name: "Rak Dasar".to_string(),
            geometry: make_box_geometry(500.0, 460.0, 18.0, [36.0, 0.0, 0.0]),
            material: wood_material(),
        },
        AssemblyPartInput {
            id: "upper_shelf".to_string(),
            name: "Rak Atas".to_string(),
            geometry: make_box_geometry(500.0, 460.0, 18.0, [36.0, 0.0, 300.0]),
            material: wood_material(),
        },
        AssemblyPartInput {
            id: "cleat".to_string(),
            name: "Tundan Kiri".to_string(),
            geometry: make_box_geometry(20.0, 460.0, 20.0, [36.0, 0.0, 280.0]),
            material: wood_material(),
        },
    ];

    let constraints = vec![
        ConstraintInput {
            id: "fix_fl".to_string(),
            constraint_type: "fixed".to_string(),
            label: Some("Tumpuan Depan Kiri".to_string()),
            part_id: Some("leg_l".to_string()),
            polygon_mm: vec![[0.0, 0.0, 0.0], [36.0, 0.0, 0.0], [36.0, 30.0, 0.0], [0.0, 30.0, 0.0]],
            holes_mm: vec![],
            plane_normal: [0.0, 0.0, -1.0],
            selection_tolerance_mm: 0.5,
        },
        ConstraintInput {
            id: "fix_bl".to_string(),
            constraint_type: "fixed".to_string(),
            label: Some("Tumpuan Belakang Kiri".to_string()),
            part_id: Some("leg_l".to_string()),
            polygon_mm: vec![[0.0, 430.0, 0.0], [36.0, 430.0, 0.0], [36.0, 460.0, 0.0], [0.0, 460.0, 0.0]],
            holes_mm: vec![],
            plane_normal: [0.0, 0.0, -1.0],
            selection_tolerance_mm: 0.5,
        },
        ConstraintInput {
            id: "fix_fr".to_string(),
            constraint_type: "fixed".to_string(),
            label: Some("Tumpuan Depan Kanan".to_string()),
            part_id: Some("leg_r".to_string()),
            polygon_mm: vec![[536.0, 0.0, 0.0], [572.0, 0.0, 0.0], [572.0, 30.0, 0.0], [536.0, 30.0, 0.0]],
            holes_mm: vec![],
            plane_normal: [0.0, 0.0, -1.0],
            selection_tolerance_mm: 0.5,
        },
        ConstraintInput {
            id: "fix_br".to_string(),
            constraint_type: "fixed".to_string(),
            label: Some("Tumpuan Belakang Kanan".to_string()),
            part_id: Some("leg_r".to_string()),
            polygon_mm: vec![[536.0, 430.0, 0.0], [572.0, 430.0, 0.0], [572.0, 460.0, 0.0], [536.0, 460.0, 0.0]],
            holes_mm: vec![],
            plane_normal: [0.0, 0.0, -1.0],
            selection_tolerance_mm: 0.5,
        },
    ];

    let joints = vec![
        JointInput {
            id: "j_low_l".to_string(),
            part_a_id: "leg_l".to_string(),
            part_b_id: "low_shelf".to_string(),
            mode: "bonded".to_string(),
            contact_points_mm: vec![[36.0, 230.0, 9.0]],
            contact_normal: Some([1.0, 0.0, 0.0]),
            area_mm2: Some(8280.0),
            gap_mm: Some(0.0),
            tolerance_mm: 1.5,
        },
        JointInput {
            id: "j_low_r".to_string(),
            part_a_id: "leg_r".to_string(),
            part_b_id: "low_shelf".to_string(),
            mode: "bonded".to_string(),
            contact_points_mm: vec![[536.0, 230.0, 9.0]],
            contact_normal: Some([-1.0, 0.0, 0.0]),
            area_mm2: Some(8280.0),
            gap_mm: Some(0.0),
            tolerance_mm: 1.5,
        },
        JointInput {
            id: "j_up_l".to_string(),
            part_a_id: "leg_l".to_string(),
            part_b_id: "upper_shelf".to_string(),
            mode: "bonded".to_string(),
            contact_points_mm: vec![[36.0, 230.0, 309.0]],
            contact_normal: Some([1.0, 0.0, 0.0]),
            area_mm2: Some(8280.0),
            gap_mm: Some(0.0),
            tolerance_mm: 1.5,
        },
        JointInput {
            id: "j_up_r".to_string(),
            part_a_id: "leg_r".to_string(),
            part_b_id: "upper_shelf".to_string(),
            mode: "bonded".to_string(),
            contact_points_mm: vec![[536.0, 230.0, 309.0]],
            contact_normal: Some([-1.0, 0.0, 0.0]),
            area_mm2: Some(8280.0),
            gap_mm: Some(0.0),
            tolerance_mm: 1.5,
        },
        JointInput {
            id: "j_cl_l".to_string(),
            part_a_id: "leg_l".to_string(),
            part_b_id: "cleat".to_string(),
            mode: "bonded".to_string(),
            contact_points_mm: vec![[36.0, 230.0, 290.0]],
            contact_normal: Some([1.0, 0.0, 0.0]),
            area_mm2: Some(9200.0),
            gap_mm: Some(0.0),
            tolerance_mm: 1.5,
        },
        JointInput {
            id: "j_cl_up".to_string(),
            part_a_id: "cleat".to_string(),
            part_b_id: "upper_shelf".to_string(),
            mode: "bonded".to_string(),
            contact_points_mm: vec![[46.0, 230.0, 300.0]],
            contact_normal: Some([0.0, 0.0, 1.0]),
            area_mm2: Some(9200.0),
            gap_mm: Some(0.0),
            tolerance_mm: 1.5,
        },
    ];

    let input = AnalyzeStressInput {
        case_id: Some("FLOOR-SHELF-NFIX".to_string()),
        solver_dir: None,
        geometry: SurfaceGeometryInput::default(),
        material: MaterialInput::default(),
        constraints,
        loads: vec![LoadInput {
            id: "load_upper".to_string(),
            entity_type: "Face".to_string(),
            label: Some("Rak Atas".to_string()),
            part_id: Some("upper_shelf".to_string()),
            force_n: 600.0,
            direction_vector: [0.0, 0.0, -1.0],
            segment_mm: None,
            polygon_mm: Some(vec![
                [36.0, 0.0, 318.0],
                [536.0, 0.0, 318.0],
                [536.0, 460.0, 318.0],
                [36.0, 460.0, 318.0],
            ]),
            holes_mm: vec![],
            plane_normal: Some([0.0, 0.0, 1.0]),
            selection_tolerance_mm: 0.5,
        }],
        gravity: Default::default(),
        mesh_options: MeshOptionsInput {
            min_element_size_mm: Some(15.0),
            max_element_size_mm: Some(32.0),
            min_thickness_layers: 2,
        },
        solver_options: SolverOptionsInput::default(),
        parts,
        joints,
        lifetime_options: None,
    };

    let res = match solve(&dummy_request(Command::AnalyzeStress(Box::new(input)))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(r),
        } => r,
        other => panic!("Expected floor-level shelf assembly to solve cleanly, got {other:?}"),
    };
    println!(
        "FLOOR SHELF NFIX: RF={:?}, err={:.5}%, disp={:.4}mm",
        res.equilibrium_check.reaction_force_n,
        res.equilibrium_check.force_error_percent,
        res.summary.max_displacement_mm,
    );
    assert!(res.equilibrium_check.valid);
    assert!(
        res.equilibrium_check.force_error_percent < 0.2,
        "Expected force_error_percent < 0.2%, got {}",
        res.equilibrium_check.force_error_percent
    );
}

#[test]
fn verifies_nine_part_thin_panel_coffee_table_solves_fast_and_equilibrated() {
    let parts = vec![
        AssemblyPartInput {
            id: "top_base".to_string(),
            name: "Top - dasar krem".to_string(),
            geometry: make_box_geometry(960.0, 540.0, 18.0, [0.0, 0.0, 446.0]),
            material: wood_material(),
        },
        AssemblyPartInput {
            id: "top_inlay".to_string(),
            name: "Top - bidang navy".to_string(),
            geometry: make_box_geometry(926.0, 506.0, 6.0, [17.0, 17.0, 464.0]),
            material: wood_material(),
        },
        AssemblyPartInput {
            id: "trim_f".to_string(),
            name: "Top - tepian depan".to_string(),
            geometry: make_box_geometry(960.0, 270.0, 6.0, [0.0, 0.0, 464.0]),
            material: wood_material(),
        },
        AssemblyPartInput {
            id: "trim_b".to_string(),
            name: "Top - tepian belakang".to_string(),
            geometry: make_box_geometry(960.0, 270.0, 6.0, [0.0, 270.0, 464.0]),
            material: wood_material(),
        },
        AssemblyPartInput {
            id: "leg_l".to_string(),
            name: "Penopang lengkung kiri".to_string(),
            geometry: make_box_geometry(32.0, 458.0, 396.0, [106.0, 41.0, 50.0]),
            material: wood_material(),
        },
        AssemblyPartInput {
            id: "leg_r".to_string(),
            name: "Penopang lengkung kanan".to_string(),
            geometry: make_box_geometry(32.0, 458.0, 396.0, [822.0, 41.0, 50.0]),
            material: wood_material(),
        },
        AssemblyPartInput {
            id: "low_shelf".to_string(),
            name: "Rak bawah navy".to_string(),
            geometry: make_box_geometry(720.0, 338.0, 18.0, [120.0, 101.0, 202.0]),
            material: wood_material(),
        },
        AssemblyPartInput {
            id: "rail_f".to_string(),
            name: "Ambang depan".to_string(),
            geometry: make_box_geometry(712.0, 26.0, 28.0, [124.0, 114.0, 418.0]),
            material: wood_material(),
        },
        AssemblyPartInput {
            id: "rail_b".to_string(),
            name: "Ambang belakang".to_string(),
            geometry: make_box_geometry(712.0, 26.0, 28.0, [124.0, 400.0, 418.0]),
            material: wood_material(),
        },
    ];

    let constraints = vec![
        ConstraintInput {
            id: "fix_l1".to_string(),
            constraint_type: "fixed".to_string(),
            label: None,
            part_id: Some("leg_l".to_string()),
            polygon_mm: vec![[106.0, 41.0, 50.0], [138.0, 41.0, 50.0], [138.0, 85.0, 50.0], [106.0, 85.0, 50.0]],
            holes_mm: vec![],
            plane_normal: [0.0, 0.0, -1.0],
            selection_tolerance_mm: 0.5,
        },
        ConstraintInput {
            id: "fix_l2".to_string(),
            constraint_type: "fixed".to_string(),
            label: None,
            part_id: Some("leg_l".to_string()),
            polygon_mm: vec![[106.0, 455.0, 50.0], [138.0, 455.0, 50.0], [138.0, 499.0, 50.0], [106.0, 499.0, 50.0]],
            holes_mm: vec![],
            plane_normal: [0.0, 0.0, -1.0],
            selection_tolerance_mm: 0.5,
        },
        ConstraintInput {
            id: "fix_r1".to_string(),
            constraint_type: "fixed".to_string(),
            label: None,
            part_id: Some("leg_r".to_string()),
            polygon_mm: vec![[822.0, 41.0, 50.0], [854.0, 41.0, 50.0], [854.0, 85.0, 50.0], [822.0, 85.0, 50.0]],
            holes_mm: vec![],
            plane_normal: [0.0, 0.0, -1.0],
            selection_tolerance_mm: 0.5,
        },
        ConstraintInput {
            id: "fix_r2".to_string(),
            constraint_type: "fixed".to_string(),
            label: None,
            part_id: Some("leg_r".to_string()),
            polygon_mm: vec![[822.0, 455.0, 50.0], [854.0, 455.0, 50.0], [854.0, 499.0, 50.0], [822.0, 499.0, 50.0]],
            holes_mm: vec![],
            plane_normal: [0.0, 0.0, -1.0],
            selection_tolerance_mm: 0.5,
        },
    ];

    let mk_joint = |id: &str, a: &str, b: &str| JointInput {
        id: id.to_string(),
        part_a_id: a.to_string(),
        part_b_id: b.to_string(),
        mode: "bonded".to_string(),
        contact_points_mm: vec![],
        contact_normal: None,
        area_mm2: None,
        gap_mm: None,
        tolerance_mm: 2.0,
    };
    let joints = vec![
        mk_joint("j1", "leg_l", "top_base"),
        mk_joint("j2", "leg_r", "top_base"),
        mk_joint("j3", "leg_l", "low_shelf"),
        mk_joint("j4", "leg_r", "low_shelf"),
        mk_joint("j5", "leg_l", "rail_f"),
        mk_joint("j6", "leg_r", "rail_f"),
        mk_joint("j7", "rail_f", "top_base"),
        mk_joint("j8", "leg_l", "rail_b"),
        mk_joint("j9", "leg_r", "rail_b"),
        mk_joint("j10", "rail_b", "top_base"),
        mk_joint("j11", "top_base", "top_inlay"),
        mk_joint("j12", "top_base", "trim_f"),
        mk_joint("j13", "top_base", "trim_b"),
        mk_joint("j14", "trim_f", "trim_b"),
        mk_joint("j15", "top_inlay", "trim_f"),
        mk_joint("j16", "top_inlay", "trim_b"),
    ];

    let input = AnalyzeStressInput {
        case_id: Some("COFFEE-TABLE-9PART".to_string()),
        solver_dir: None,
        geometry: SurfaceGeometryInput::default(),
        material: MaterialInput::default(),
        constraints,
        loads: vec![
            LoadInput {
                id: "load_top".to_string(),
                entity_type: "Face".to_string(),
                label: Some("Top Inlay 80kg".to_string()),
                part_id: Some("top_inlay".to_string()),
                force_n: 784.53,
                direction_vector: [0.0, 0.0, -1.0],
                segment_mm: None,
                polygon_mm: Some(vec![
                    [17.0, 17.0, 470.0],
                    [943.0, 17.0, 470.0],
                    [943.0, 523.0, 470.0],
                    [17.0, 523.0, 470.0],
                ]),
                holes_mm: vec![],
                plane_normal: Some([0.0, 0.0, 1.0]),
                selection_tolerance_mm: 0.5,
            },
            LoadInput {
                id: "load_low".to_string(),
                entity_type: "Face".to_string(),
                label: Some("Rak Bawah 80kg".to_string()),
                part_id: Some("low_shelf".to_string()),
                force_n: 784.53,
                direction_vector: [0.0, 0.0, -1.0],
                segment_mm: None,
                polygon_mm: Some(vec![
                    [120.0, 101.0, 220.0],
                    [840.0, 101.0, 220.0],
                    [840.0, 439.0, 220.0],
                    [120.0, 439.0, 220.0],
                ]),
                holes_mm: vec![],
                plane_normal: Some([0.0, 0.0, 1.0]),
                selection_tolerance_mm: 0.5,
            },
        ],
        gravity: Default::default(),
        mesh_options: MeshOptionsInput::default(),
        solver_options: SolverOptionsInput::default(),
        parts,
        joints,
        lifetime_options: None,
    };

    let res = match solve(&dummy_request(Command::AnalyzeStress(Box::new(input)))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(r),
        } => r,
        other => panic!("Expected 9-part thin-panel coffee table to solve cleanly, got {other:?}"),
    };
    println!(
        "COFFEE TABLE 9-PART: runtime_ms={}, nodes={}, elems={}, disp={:.4}mm, err={:.5}%",
        res.solver_info.runtime_ms,
        res.solver_info.volume_nodes,
        res.solver_info.volume_elements,
        res.summary.max_displacement_mm,
        res.equilibrium_check.force_error_percent,
    );
    assert!(res.equilibrium_check.valid);
    assert!(
        res.equilibrium_check.force_error_percent < 0.2,
        "Expected force_error_percent < 0.2%, got {}",
        res.equilibrium_check.force_error_percent
    );
    assert!(
        res.solver_info.volume_elements < 40_000,
        "Expected volume_elements < 40000 with adaptive sheet budget, got {}",
        res.solver_info.volume_elements
    );
    assert!(
        res.solver_info.runtime_ms < 45_000,
        "Expected 9-part coffee table solve < 45s, took {} ms",
        res.solver_info.runtime_ms
    );
}

#[test]
fn verifies_sliver_beveled_curved_frame_meshes_fast_without_timeout() {
    let vertices_mm = vec![
        [0.0, 0.0, 0.0],       // 0
        [24.0, 0.0, 0.0],      // 1
        [24.0, 430.0, 0.0],    // 2
        [0.0, 429.85, 0.0],    // 3 chamfered Y corner bottom
        [0.0, 0.0, 450.0],     // 4
        [24.0, 0.0, 450.0],    // 5
        [24.0, 430.0, 450.0],  // 6
        [0.0, 429.85, 450.0],  // 7 chamfered Y corner top
        [0.0, 45.0, 45.0],     // 8 hole
        [24.0, 45.0, 45.0],    // 9
        [24.0, 385.0, 45.0],   // 10
        [0.0, 385.0, 45.0],    // 11
        [0.0, 45.0, 405.0],    // 12
        [24.0, 45.0, 405.0],   // 13
        [24.0, 385.0, 405.0],  // 14
        [0.0, 385.0, 405.0],   // 15
        [0.0, -0.005, 225.0],  // 16 ultra-thin 0.005 mm sliver vertex on 450 mm edge
        [0.15, 430.0, 0.0],    // 17 chamfered X corner bottom
        [0.15, 430.0, 450.0],  // 18 chamfered X corner top
    ];
    let triangles = vec![
        // Bottom z=0 (-Z)
        [0, 3, 2], [0, 2, 1], [3, 17, 2],
        // Top z=450 (+Z)
        [4, 5, 6], [4, 6, 7], [7, 6, 18],
        // Chamfer strip 0.15 x 450 mm
        [3, 7, 18], [3, 18, 17],
        // Back wall y=430 (+Y)
        [2, 17, 18], [2, 18, 6],
        // Front wall y=0 (-Y) split at sliver vertex 16
        [0, 1, 5], [0, 5, 16], [16, 5, 4],
        // Hole inner walls
        [8, 9, 10], [8, 10, 11],
        [9, 8, 12], [9, 12, 13],
        [13, 12, 15], [13, 15, 14],
        [10, 14, 15], [10, 15, 11],
        // Right holed face x=24 (+X)
        [1, 2, 10], [1, 10, 9],
        [2, 6, 14], [2, 14, 10],
        [6, 5, 13], [6, 13, 14],
        [5, 1, 9], [5, 9, 13],
        // Left holed face x=0 (-X) + sliver [0, 16, 4]
        [0, 8, 11], [0, 11, 3],
        [3, 11, 15], [3, 15, 7],
        [7, 15, 12], [7, 12, 4],
        [4, 12, 8], [4, 8, 0],
        [0, 16, 4],
    ];

    let input = AnalyzeStressInput {
        case_id: Some("SLIVER-BEVEL-SIDE-FRAME".to_string()),
        solver_dir: None,
        geometry: SurfaceGeometryInput {
            vertices_mm,
            triangles,
            part_name: Some("Sisi kiri bevel".to_string()),
        },
        material: wood_material(),
        constraints: vec![ConstraintInput {
            id: "fix_bottom".to_string(),
            constraint_type: "fixed".to_string(),
            label: Some("Alas Kaki".to_string()),
            part_id: None,
            polygon_mm: vec![[0.0, 0.0, 0.0], [24.0, 0.0, 0.0], [24.0, 430.0, 0.0], [0.0, 430.0, 0.0]],
            holes_mm: vec![],
            plane_normal: [0.0, 0.0, -1.0],
            selection_tolerance_mm: 0.5,
        }],
        loads: vec![LoadInput {
            id: "top_push".to_string(),
            entity_type: "Face".to_string(),
            label: Some("Sisi Atas".to_string()),
            part_id: None,
            force_n: 800.0,
            direction_vector: [0.0, 0.0, -1.0],
            segment_mm: None,
            polygon_mm: Some(vec![[0.0, 0.0, 450.0], [24.0, 0.0, 450.0], [24.0, 430.0, 450.0], [0.0, 430.0, 450.0]]),
            holes_mm: vec![],
            plane_normal: Some([0.0, 0.0, 1.0]),
            selection_tolerance_mm: 0.5,
        }],
        gravity: Default::default(),
        mesh_options: MeshOptionsInput::default(),
        solver_options: SolverOptionsInput::default(),
        parts: vec![],
        joints: vec![],
        lifetime_options: None,
    };

    let res = match solve(&dummy_request(Command::AnalyzeStress(Box::new(input)))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(r),
        } => r,
        other => panic!("Expected sliver-beveled frame to solve cleanly without timeout, got {other:?}"),
    };
    println!(
        "SLIVER BEVEL FRAME: runtime_ms={}, elems={}, disp={:.4}mm, err={:.5}%",
        res.solver_info.runtime_ms,
        res.solver_info.volume_elements,
        res.summary.max_displacement_mm,
        res.equilibrium_check.force_error_percent,
    );
    assert!(res.equilibrium_check.valid);
    assert!(
        res.equilibrium_check.force_error_percent < 0.2,
        "Expected force_error_percent < 0.2%, got {}",
        res.equilibrium_check.force_error_percent
    );
    assert!(
        res.solver_info.runtime_ms < 20_000,
        "Expected sliver-beveled frame solve < 20s, took {} ms",
        res.solver_info.runtime_ms
    );
}

#[test]
fn detects_buckling_on_slender_mdf_column_even_when_static_sf_appears_safe() {
    let mdf = MaterialInput {
        id: "mdf_18".to_string(),
        name: "MDF 18 mm".to_string(),
        elastic_modulus_mpa: 2400.0,
        poisson_ratio: 0.25,
        bending_strength_mpa: 20.0,
        density_kg_m3: Some(720.0),
        category: Some("fibreboard".to_string()),
        ..Default::default()
    };

    let input = AnalyzeStressInput {
        case_id: Some("BUCKLING-SLENDER-MDF".to_string()),
        solver_dir: None,
        geometry: make_box_geometry(500.0, 12.0, 1800.0, [0.0, 0.0, 0.0]),
        material: mdf,
        constraints: vec![ConstraintInput {
            id: "fix_base".to_string(),
            constraint_type: "fixed".to_string(),
            label: Some("Dasar Kolom".to_string()),
            part_id: None,
            polygon_mm: vec![[0.0, 0.0, 0.0], [500.0, 0.0, 0.0], [500.0, 12.0, 0.0], [0.0, 12.0, 0.0]],
            holes_mm: vec![],
            plane_normal: [0.0, 0.0, -1.0],
            selection_tolerance_mm: 0.5,
        }],
        loads: vec![LoadInput {
            id: "top_axial".to_string(),
            entity_type: "Face".to_string(),
            label: Some("Tekanan Atas".to_string()),
            part_id: None,
            force_n: 500.0,
            direction_vector: [0.0, 0.0, -1.0],
            segment_mm: None,
            polygon_mm: Some(vec![
                [0.0, 0.0, 1800.0],
                [500.0, 0.0, 1800.0],
                [500.0, 12.0, 1800.0],
                [0.0, 12.0, 1800.0],
            ]),
            holes_mm: vec![],
            plane_normal: Some([0.0, 0.0, 1.0]),
            selection_tolerance_mm: 0.5,
        }],
        gravity: Default::default(),
        mesh_options: MeshOptionsInput::default(),
        solver_options: SolverOptionsInput::default(),
        parts: vec![],
        joints: vec![],
        lifetime_options: None,
    };

    let res = match solve(&dummy_request(Command::AnalyzeStress(Box::new(input)))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(r),
        } => r,
        other => panic!("Expected slender MDF column buckling solve to succeed, got {other:?}"),
    };
    let b_sf = res
        .summary
        .buckling_factor
        .expect("Expected buckling_factor for 500x12x1800 column");
    assert!(
        b_sf > 0.10 && b_sf < 0.65,
        "Expected Euler buckling factor ~0.28 for 500x12x1800 MDF under 500N, got {b_sf}"
    );
    assert_eq!(res.summary.status_aman, "KRITIS");
    assert!(res.summary.min_safety_factor < 1.0);
    assert!(
        res.warnings.iter().any(|w| w.to_lowercase().contains("tekuk")),
        "Expected buckling warning in {:?}",
        res.warnings
    );
}

#[test]
fn detects_knockdown_joint_pullout_on_cantilever_shelf_and_flags_critical() {
    let mut parts = vec![
        AssemblyPartInput {
            id: "wall".to_string(),
            name: "Dinding Samping".to_string(),
            geometry: make_box_geometry(24.0, 380.0, 300.0, [0.0, 0.0, 0.0]),
            material: wood_material(),
        },
        AssemblyPartInput {
            id: "shelf".to_string(),
            name: "Rak Kantilever".to_string(),
            geometry: make_box_geometry(250.0, 380.0, 18.0, [24.0, 0.0, 180.0]),
            material: wood_material(),
        },
    ];
    for p in &mut parts {
        p.material.category = Some("engineered_wood".to_string());
    }

    let input = AnalyzeStressInput {
        case_id: Some("LJOINT-KNOCKDOWN-PULLOUT".to_string()),
        solver_dir: None,
        geometry: SurfaceGeometryInput::default(),
        material: MaterialInput::default(),
        constraints: vec![ConstraintInput {
            id: "fix_wall_bot".to_string(),
            constraint_type: "fixed".to_string(),
            label: None,
            part_id: Some("wall".to_string()),
            polygon_mm: vec![[0.0, 0.0, 0.0], [24.0, 0.0, 0.0], [24.0, 380.0, 0.0], [0.0, 380.0, 0.0]],
            holes_mm: vec![],
            plane_normal: [0.0, 0.0, -1.0],
            selection_tolerance_mm: 0.5,
        }],
        loads: vec![LoadInput {
            id: "shelf_tip".to_string(),
            entity_type: "Edge".to_string(),
            label: None,
            part_id: Some("shelf".to_string()),
            force_n: 300.0,
            direction_vector: [0.0, 0.0, -1.0],
            segment_mm: Some([[274.0, 0.0, 198.0], [274.0, 380.0, 198.0]]),
            polygon_mm: None,
            holes_mm: vec![],
            plane_normal: None,
            selection_tolerance_mm: 0.5,
        }],
        gravity: Default::default(),
        mesh_options: MeshOptionsInput::default(),
        solver_options: SolverOptionsInput::default(),
        parts,
        joints: vec![JointInput {
            id: "joint_kd_l".to_string(),
            part_a_id: "shelf".to_string(),
            part_b_id: "wall".to_string(),
            mode: "knockdown".to_string(),
            contact_points_mm: vec![[24.0, 100.0, 189.0], [24.0, 280.0, 189.0]],
            contact_normal: Some([-1.0, 0.0, 0.0]),
            area_mm2: Some(380.0 * 18.0),
            gap_mm: Some(0.0),
            tolerance_mm: 1.5,
        }],
        lifetime_options: None,
    };

    let res = match solve(&dummy_request(Command::AnalyzeStress(Box::new(input)))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(r),
        } => r,
        other => panic!("Expected knockdown cantilever joint solve to succeed, got {other:?}"),
    };
    let j_sf = res
        .summary
        .min_joint_safety_factor
        .expect("Expected min_joint_safety_factor on assembly");
    assert!(
        j_sf < 1.0,
        "Expected knockdown cantilever pry to flag joint pullout SF < 1.0, got {j_sf}"
    );
    assert!(res.summary.min_safety_factor < 1.0);
    assert_eq!(res.summary.status_aman, "KRITIS");
    assert!(
        res.joint_warnings.iter().any(|w| w.to_lowercase().contains("tercabut")),
        "Expected joint pullout warning in {:?}",
        res.joint_warnings
    );
}

#[test]
fn applies_local_axes_for_tilted_solid_wood_and_matches_nominal_sf() {
    let angle = std::f64::consts::FRAC_PI_4;
    let c = angle.cos();
    let s = angle.sin();
    let mut base_geom = make_box_geometry(400.0, 80.0, 20.0, [0.0, 0.0, 0.0]);
    for v in &mut base_geom.vertices_mm {
        let [x, y, z] = *v;
        *v = [x * c - y * s, x * s + y * c, z];
    }

    let make_input = |grain: &str| {
        let mut mat = MaterialInput {
            id: "kayu_jati".to_string(),
            name: "Kayu Jati".to_string(),
            elastic_modulus_mpa: 12000.0,
            poisson_ratio: 0.35,
            bending_strength_mpa: 90.0,
            density_kg_m3: Some(650.0),
            category: Some("solid_wood".to_string()),
            grain_direction: Some(grain.to_string()),
            local_axes: Some([[c, s, 0.0], [-s, c, 0.0], [0.0, 0.0, 1.0]]),
            ..Default::default()
        };
        mat.grain_direction = Some(grain.to_string());
        let p0 = [0.0, 0.0, 0.0];
        let p1 = [-80.0 * s, 80.0 * c, 0.0];
        let p2 = [-80.0 * s, 80.0 * c, 20.0];
        let p3 = [0.0, 0.0, 20.0];
        let tip0 = [400.0 * c, 400.0 * s, 20.0];
        let tip1 = [400.0 * c - 80.0 * s, 400.0 * s + 80.0 * c, 20.0];

        AnalyzeStressInput {
            case_id: Some(format!("TILTED-WOOD-{grain}")),
            solver_dir: None,
            geometry: base_geom.clone(),
            material: mat,
            constraints: vec![ConstraintInput {
                id: "fix_root".to_string(),
                constraint_type: "fixed".to_string(),
                label: None,
                part_id: None,
                polygon_mm: vec![p0, p1, p2, p3],
                holes_mm: vec![],
                plane_normal: [-c, -s, 0.0],
                selection_tolerance_mm: 0.5,
            }],
            loads: vec![LoadInput {
                id: "tip".to_string(),
                entity_type: "Edge".to_string(),
                label: None,
                part_id: None,
                force_n: 300.0,
                direction_vector: [0.0, 0.0, -1.0],
                segment_mm: Some([tip0, tip1]),
                polygon_mm: None,
                holes_mm: vec![],
                plane_normal: None,
                selection_tolerance_mm: 0.5,
            }],
            gravity: Default::default(),
            mesh_options: MeshOptionsInput::default(),
            solver_options: SolverOptionsInput::default(),
            parts: vec![],
            joints: vec![],
            lifetime_options: None,
        }
    };

    let parallel = match solve(&dummy_request(Command::AnalyzeStress(Box::new(make_input("x"))))) {
        Outcome::Succeeded { result: JobResult::StressAnalysis(r) } => r,
        other => panic!("Expected tilted parallel wood solve, got {other:?}"),
    };
    let cross = match solve(&dummy_request(Command::AnalyzeStress(Box::new(make_input("y"))))) {
        Outcome::Succeeded { result: JobResult::StressAnalysis(r) } => r,
        other => panic!("Expected tilted cross-grain wood solve, got {other:?}"),
    };

    assert_eq!(parallel.parts_summary[0].grain_axis_used.as_deref(), Some("Sumbu Lokal X"));
    assert_eq!(cross.parts_summary[0].grain_axis_used.as_deref(), Some("Sumbu Lokal Y"));
    assert!(
        cross.summary.min_safety_factor < parallel.summary.min_safety_factor * 0.35,
        "Expected local cross-grain SF ({}) << parallel SF ({})",
        cross.summary.min_safety_factor,
        parallel.summary.min_safety_factor
    );
    let cross_nom = cross.summary.nominal_safety_factor.unwrap_or(999.0);
    assert!(
        cross_nom < parallel.summary.min_safety_factor * 0.5,
        "Expected cross-grain nominal SF ({cross_nom}) to also reflect orthotropic weakness, vs parallel ({})",
        parallel.summary.min_safety_factor
    );
}

#[test]
fn evaluates_tempered_glass_using_rankine_tensile_criterion_and_matches_nominal_sf() {
    let glass = MaterialInput {
        id: "kaca_tempered".to_string(),
        name: "Kaca Tempered".to_string(),
        elastic_modulus_mpa: 70_000.0,
        poisson_ratio: 0.22,
        bending_strength_mpa: 120.0,
        density_kg_m3: Some(2500.0),
        category: Some("brittle_glass_stone".to_string()),
        ..Default::default()
    };

    let input = AnalyzeStressInput {
        case_id: Some("GLASS-RANKINE-TEST".to_string()),
        solver_dir: None,
        geometry: make_box_geometry(400.0, 200.0, 10.0, [0.0, 0.0, 0.0]),
        material: glass,
        constraints: vec![make_board_edge_constraint("fix_left", "left", 400.0, 200.0, 10.0)],
        loads: vec![LoadInput {
            id: "tip_glass".to_string(),
            entity_type: "Edge".to_string(),
            label: None,
            part_id: None,
            force_n: 2000.0,
            direction_vector: [0.0, 0.0, -1.0],
            segment_mm: Some([[400.0, 0.0, 10.0], [400.0, 200.0, 10.0]]),
            polygon_mm: None,
            holes_mm: vec![],
            plane_normal: None,
            selection_tolerance_mm: 0.5,
        }],
        gravity: Default::default(),
        mesh_options: MeshOptionsInput::default(),
        solver_options: SolverOptionsInput::default(),
        parts: vec![],
        joints: vec![],
        lifetime_options: None,
    };

    let res = match solve(&dummy_request(Command::AnalyzeStress(Box::new(input)))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(r),
        } => r,
        other => panic!("Expected glass brittle test solve, got {other:?}"),
    };
    assert_eq!(res.summary.status_aman, "KRITIS");
    assert!(res.summary.min_safety_factor < 1.0);
    let nom = res.summary.nominal_safety_factor.expect("nominal SF present");
    assert!(
        nom < 1.0,
        "Expected nominal_safety_factor ({nom}) to also flag < 1.0 on overloaded glass"
    );
}

#[test]
fn verifies_joint_failure_with_safe_boards_reports_joint_separation() {
    // Dua papan tebal & kuat (Kayu Jati, tebal 80 mm) sehingga kedua part aman secara material (status_aman == "AMAN"),
    // tetapi sambungan knockdown 1 pengikat (contact_points_mm.len() == 1 -> fastener_count = 1)
    // menerima tarik/geser > kapasitas 500 N sehingga joint_sf < 1.0.
    let strong_wood = MaterialInput {
        id: "kayu_jati".to_string(),
        name: "Kayu Jati (Teak)".to_string(),
        elastic_modulus_mpa: 12_000.0,
        poisson_ratio: 0.35,
        bending_strength_mpa: 90.0,
        density_kg_m3: Some(650.0),
        category: Some("solid_wood".to_string()),
        ..Default::default()
    };

    let parts = vec![
        AssemblyPartInput {
            id: "wall_board".to_string(),
            name: "Papan Samping".to_string(),
            geometry: make_box_geometry(60.0, 200.0, 200.0, [0.0, 0.0, 0.0]),
            material: strong_wood.clone(),
        },
        AssemblyPartInput {
            id: "shelf_board".to_string(),
            name: "Papan Rak Tebal".to_string(),
            geometry: make_box_geometry(120.0, 200.0, 80.0, [60.0, 0.0, 60.0]),
            material: strong_wood,
        },
    ];

    let input = AnalyzeStressInput {
        case_id: Some("JOINT-FAIL-SAFE-BOARDS".to_string()),
        solver_dir: None,
        geometry: SurfaceGeometryInput::default(),
        material: MaterialInput::default(),
        constraints: vec![ConstraintInput {
            id: "fix_wall_left".to_string(),
            constraint_type: "fixed".to_string(),
            label: Some("Tumpuan Papan Samping".to_string()),
            part_id: Some("wall_board".to_string()),
            polygon_mm: vec![
                [0.0, 0.0, 0.0],
                [0.0, 200.0, 0.0],
                [0.0, 200.0, 200.0],
                [0.0, 0.0, 200.0],
            ],
            holes_mm: vec![],
            plane_normal: [-1.0, 0.0, 0.0],
            selection_tolerance_mm: 0.5,
        }],
        loads: vec![LoadInput {
            id: "pull_shelf_end".to_string(),
            entity_type: "Face".to_string(),
            label: Some("Beban Tarik Papan".to_string()),
            part_id: Some("shelf_board".to_string()),
            force_n: 1200.0,
            direction_vector: [1.0, 0.0, 0.0],
            segment_mm: None,
            polygon_mm: Some(vec![
                [180.0, 0.0, 60.0],
                [180.0, 200.0, 60.0],
                [180.0, 200.0, 140.0],
                [180.0, 0.0, 140.0],
            ]),
            holes_mm: vec![],
            plane_normal: Some([1.0, 0.0, 0.0]),
            selection_tolerance_mm: 0.5,
        }],
        gravity: Default::default(),
        mesh_options: MeshOptionsInput::default(),
        solver_options: SolverOptionsInput::default(),
        parts,
        joints: vec![JointInput {
            id: "joint_kd_single".to_string(),
            part_a_id: "shelf_board".to_string(),
            part_b_id: "wall_board".to_string(),
            mode: "knockdown".to_string(),
            contact_points_mm: vec![[60.0, 100.0, 100.0]],
            contact_normal: Some([1.0, 0.0, 0.0]),
            area_mm2: Some(200.0 * 80.0),
            gap_mm: Some(0.0),
            tolerance_mm: 1.5,
        }],
        lifetime_options: None,
    };

    let res = match solve(&dummy_request(Command::AnalyzeStress(Box::new(input)))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(r),
        } => r,
        other => panic!("Expected safe-boards joint failure solve to succeed, got {other:?}"),
    };

    println!(
        "JOINT FAIL SAFE BOARDS: min_sf={:.3}, joint_sf={:?}, cause={}, mode={}, style={:?}, label={}, parts={:?}",
        res.summary.min_safety_factor,
        res.summary.min_joint_safety_factor,
        res.fracture.failure_cause,
        res.fracture.mode,
        res.fracture.fracture_style,
        res.fracture.label_required,
        res.parts_summary
            .iter()
            .map(|p| (p.id.as_str(), p.min_safety_factor, p.status_aman))
            .collect::<Vec<_>>()
    );

    assert!(
        res.summary.min_safety_factor < 1.0,
        "Expected overall min_safety_factor < 1.0, got {}",
        res.summary.min_safety_factor
    );
    assert_eq!(res.parts_summary.len(), 2);
    assert!(
        res.parts_summary
            .iter()
            .all(|p| p.min_safety_factor >= 1.0 && p.status_aman == "AMAN"),
        "Expected all parts to remain AMAN with SF >= 1.0, got {:?}",
        res.parts_summary
    );
    assert!(res.fracture.available);
    assert_eq!(res.fracture.failure_cause, "joint_failure");
    assert_eq!(res.fracture.mode, "joint_separation");
    assert_eq!(
        res.fracture.fracture_style.as_deref(),
        Some("joint_separation")
    );
    assert_eq!(res.fracture.label_required, "Ilustrasi sambungan lepas");
    assert!(res.fracture.crack_origin_mm.is_none());
    assert!(res.fracture.crack_plane_normal.is_none());
    assert!(!res.fracture.joint_failures.is_empty());
    for jf in &res.fracture.joint_failures {
        assert!(jf.joint_sf < 1.0);
        assert!(
            jf.is_fully_detached,
            "Expected 2-board single-joint failure to mark is_fully_detached = true for {}",
            jf.joint_id
        );
        assert!(
            !jf.fastener_points_mm.is_empty(),
            "Expected fastener_points_mm for joint {}",
            jf.joint_id
        );
        assert!(
            !jf.contact_outline_segments_mm.is_empty(),
            "Expected contact_outline_segments_mm for joint {}",
            jf.joint_id
        );
    }
    assert!(
        res.fracture.crack_segments_mm.is_empty(),
        "Expected crack_segments_mm to be empty on joint_failure, got {:?}",
        res.fracture.crack_segments_mm
    );
}

#[test]
fn verifies_three_part_partial_joint_failure_keeps_part_attached() {
    let strong_wood = MaterialInput {
        id: "kayu_jati".to_string(),
        name: "Kayu Jati (Teak)".to_string(),
        elastic_modulus_mpa: 12_000.0,
        poisson_ratio: 0.35,
        bending_strength_mpa: 90.0,
        density_kg_m3: Some(650.0),
        category: Some("solid_wood".to_string()),
        ..Default::default()
    };

    let parts = vec![
        AssemblyPartInput {
            id: "wall_left".to_string(),
            name: "Dinding Kiri".to_string(),
            geometry: make_box_geometry(40.0, 120.0, 120.0, [0.0, 0.0, 0.0]),
            material: strong_wood.clone(),
        },
        AssemblyPartInput {
            id: "wall_right".to_string(),
            name: "Dinding Kanan".to_string(),
            geometry: make_box_geometry(40.0, 120.0, 120.0, [160.0, 0.0, 0.0]),
            material: strong_wood.clone(),
        },
        AssemblyPartInput {
            id: "bridge_board".to_string(),
            name: "Papan Jembatan".to_string(),
            geometry: make_box_geometry(120.0, 120.0, 40.0, [40.0, 0.0, 40.0]),
            material: strong_wood,
        },
    ];

    let input = AnalyzeStressInput {
        case_id: Some("JOINT-PARTIAL-3PART".to_string()),
        solver_dir: None,
        geometry: SurfaceGeometryInput::default(),
        material: MaterialInput::default(),
        constraints: vec![
            ConstraintInput {
                id: "fix_left".to_string(),
                constraint_type: "fixed".to_string(),
                label: Some("Tumpuan Kiri".to_string()),
                part_id: Some("wall_left".to_string()),
                polygon_mm: vec![
                    [0.0, 0.0, 0.0],
                    [0.0, 120.0, 0.0],
                    [0.0, 120.0, 120.0],
                    [0.0, 0.0, 120.0],
                ],
                holes_mm: vec![],
                plane_normal: [-1.0, 0.0, 0.0],
                selection_tolerance_mm: 0.5,
            },
            ConstraintInput {
                id: "fix_right".to_string(),
                constraint_type: "fixed".to_string(),
                label: Some("Tumpuan Kanan".to_string()),
                part_id: Some("wall_right".to_string()),
                polygon_mm: vec![
                    [200.0, 0.0, 0.0],
                    [200.0, 120.0, 0.0],
                    [200.0, 120.0, 120.0],
                    [200.0, 0.0, 120.0],
                ],
                holes_mm: vec![],
                plane_normal: [1.0, 0.0, 0.0],
                selection_tolerance_mm: 0.5,
            },
        ],
        loads: vec![LoadInput {
            id: "push_left_half".to_string(),
            entity_type: "Face".to_string(),
            label: Some("Beban Sisi Kiri".to_string()),
            part_id: Some("bridge_board".to_string()),
            force_n: 2200.0,
            direction_vector: [0.0, 0.0, -1.0],
            segment_mm: None,
            polygon_mm: Some(vec![
                [40.0, 0.0, 80.0],
                [160.0, 0.0, 80.0],
                [160.0, 120.0, 80.0],
                [40.0, 120.0, 80.0],
            ]),
            holes_mm: vec![],
            plane_normal: Some([0.0, 0.0, 1.0]),
            selection_tolerance_mm: 0.5,
        }],
        gravity: Default::default(),
        mesh_options: MeshOptionsInput::default(),
        solver_options: SolverOptionsInput::default(),
        parts,
        joints: vec![
            JointInput {
                id: "joint_left_kd".to_string(),
                part_a_id: "bridge_board".to_string(),
                part_b_id: "wall_left".to_string(),
                mode: "knockdown".to_string(),
                contact_points_mm: vec![[40.0, 60.0, 60.0]],
                contact_normal: Some([1.0, 0.0, 0.0]),
                area_mm2: Some(120.0 * 40.0),
                gap_mm: Some(0.0),
                tolerance_mm: 1.5,
            },
            JointInput {
                id: "joint_right_bonded".to_string(),
                part_a_id: "bridge_board".to_string(),
                part_b_id: "wall_right".to_string(),
                mode: "bonded".to_string(),
                contact_points_mm: vec![[160.0, 60.0, 60.0]],
                contact_normal: Some([-1.0, 0.0, 0.0]),
                area_mm2: Some(120.0 * 40.0),
                gap_mm: Some(0.0),
                tolerance_mm: 1.5,
            },
        ],
        lifetime_options: None,
    };

    let res = match solve(&dummy_request(Command::AnalyzeStress(Box::new(input)))) {
        Outcome::Succeeded {
            result: JobResult::StressAnalysis(r),
        } => r,
        other => panic!("Expected 3-part partial joint failure solve to succeed, got {other:?}"),
    };

    assert!(res.summary.min_safety_factor < 1.0);
    assert!(
        res.parts_summary
            .iter()
            .all(|p| p.min_safety_factor >= 1.0 && p.status_aman == "AMAN"),
        "Expected all 3 parts AMAN, got {:?}",
        res.parts_summary
    );
    assert_eq!(res.fracture.failure_cause, "joint_failure");
    assert_eq!(res.fracture.mode, "joint_separation");
    assert!(res.fracture.crack_segments_mm.is_empty());
    assert_eq!(res.fracture.joint_failures.len(), 1);
    let jf = &res.fracture.joint_failures[0];
    assert_eq!(jf.joint_id, "joint_left_kd");
    assert!(
        !jf.is_fully_detached,
        "Expected bridge_board to remain attached via joint_right_bonded"
    );
    assert!(!jf.fastener_points_mm.is_empty());
    assert!(!jf.contact_outline_segments_mm.is_empty());
}
