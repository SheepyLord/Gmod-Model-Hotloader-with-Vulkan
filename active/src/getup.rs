//! Getting up (ADR 0305): the engine's playroom's stand-in get-up clips, played on a carrier's body.
//!
//! A character that lies and lives gets up by a motion: from its front (head and chest up on the hands, onto hands
//! and knees, a foot planted, up) or from its back (sitting up, feet tucked under, up out of the squat). Half-Life
//! 2's characters have no such animation, and the engine's learned get-up brought none of 48 lying bodies of ours to
//! its feet; its playroom's own two clips do. They are made for the body they are played on: a recorded motion or key
//! poses, put on that body's bones with its hands and feet planted on the floor.
//!
//! The clips, and the code that makes and plays them, are the playroom's (its `getup.rs`). They are not kept in this
//! repository: the build cuts them out of the pinned source as they are (scripts/build-active.py, into
//! `../upstream/getup_own.rs`), and the module `own` below includes that text between the few things it expects to
//! find round it: the two types its methods are written against, cut to the fields they use. What is written here
//! is how a body of the bridge's is laid out for them, and how the pose a body lay in goes over into a clip.
//!
//! The playroom carries the lying pose along with the moving clip while it fades (each part keeps its offset from
//! the clip's first frame, and that offset shrinks). Its bodies are drawn part by part; a carrier's bones never
//! leave their joints, so the bridge takes only the parts' turns, and those turns, added to a clip that is already
//! folding a leg, took a knee 14 cm under the floor in the offline trial. Here each part goes from where it lay to
//! where the clip has it now, the short way, over the same 0.6 s: between two poses that are both on the floor.

use crate::math::{Q, V3};

#[allow(dead_code, non_snake_case, unused_variables, unused_mut, clippy::all)]
mod own {
    use bevy_math::prelude::*;
    use bevy_transform::components::Transform;
    use delirium_data::anim;

    /// The playroom's third clip is its idle: the get-ups are the two before it.
    pub const IDLE: usize = 2;

    /// The playroom's `Clips`, cut to what its get-up methods use.
    pub struct Clips {
        pub parents: Vec<Option<usize>>,
        pub bind: Vec<(Vec3, Quat)>,
        pub clips: Vec<(anim::Animation, Vec<Option<usize>>)>,
        pub parts: Vec<(usize, Transform)>,
        pub chest: usize,
        pub scale: (Vec<f32>, Vec<f32>),
        pub own_low: Vec<f32>,
    }

    /// The playroom's `Rise`: one get-up under way.
    pub struct Rise {
        pub clip: usize,
        pub hold: bool,
        pub t: f32,
        pub body: Transform,
        pub lay: Vec<Transform>,
    }

    include!(concat!(env!("CARGO_MANIFEST_DIR"), "/../upstream/getup_own.rs"));

    /// The two get-up clips for a body, as the playroom makes them for a body that did not come from a game.
    /// `stand`: its parts standing on a floor at height 0; `pivots`: each part's joint with its parent (the root's:
    /// anything); `shape`: each part's radius and half length, and a box's half extents for the parts that are boxes.
    pub fn clips_for(stand: &[Transform], pivots: &[Vec3], parents: &[Option<usize>], shape: &[(f32, f32, Option<Vec3>)], front: &str, back: &str) -> Option<Clips> {
        let n = stand.len();
        if n < 21 || pivots.len() != n || parents.len() != n || shape.len() != n {
            return None;
        }
        // The clips' space: the body faces +y with x to its right, its hips over the origin, the floor at z = -1.
        let left = (pivots[1] - pivots[4]).with_z(0.0).normalize_or_zero();
        if left == Vec3::ZERO {
            return None;
        }
        let forward = left.cross(Vec3::Z);
        let turn = Quat::from_rotation_z(std::f32::consts::FRAC_PI_2 - forward.y.atan2(forward.x));
        let p0 = stand[0].translation;
        let into = |v: Vec3| turn * (v - Vec3::new(p0.x, p0.y, 1.0));
        let g: Vec<Transform> = stand.iter().map(|f| Transform::from_translation(into(f.translation)).with_rotation(turn * f.rotation)).collect();
        let origin: Vec<Vec3> = (0..n).map(|k| if parents[k].is_some() { into(pivots[k]) } else { g[k].translation }).collect();
        let rig = OwnRig { parents: parents.to_vec(), stand: g.clone(), origin: origin.clone(), shape: shape.to_vec() };
        let (front_keys, back_keys) = own_keys();
        let clips = vec![
            rig.recorded("get_up_fast", front).unwrap_or_else(|| rig.clip("get_up_fast", &front_keys, true, 0.0)),
            rig.recorded("get_up_fast", back).unwrap_or_else(|| rig.clip("get_up_fast", &back_keys, true, 0.0)),
        ];
        let bind: Vec<(Vec3, Quat)> = (0..n)
            .map(|k| match parents[k] {
                None => (g[0].translation, g[0].rotation),
                Some(p) => (g[p].rotation.inverse() * (origin[k] - origin[p]), g[p].rotation.inverse() * g[k].rotation),
            })
            .collect();
        let parts: Vec<(usize, Transform)> = (0..n).map(|k| (k, Transform::from_translation(g[k].rotation.inverse() * (g[k].translation - origin[k])))).collect();
        // The first part on the hips that is no leg: the lowest of the spine.
        let chest = (0..n).find(|&k| parents[k] == Some(0) && !(1..=6).contains(&k)).unwrap_or(0);
        let own_low = shape.iter().map(|s| s.2.map_or(s.0, |b| b.min_element())).collect();
        Some(Clips { parents: parents.to_vec(), bind, clips, parts, chest, scale: Default::default(), own_low })
    }

    pub fn length(clips: &Clips, rise: &Rise) -> f32 {
        clips.clips[rise.clip].0.duration
    }
}

use bevy_math::prelude::{Quat, Vec3};
use bevy_transform::components::Transform;

fn transform(f: &(V3, Q)) -> Transform {
    Transform::from_translation(Vec3::from_array(f.0)).with_rotation(Quat::from_xyzw(f.1[0], f.1[1], f.1[2], f.1[3]).normalize())
}

fn frame(t: &Transform) -> (V3, Q) {
    let q = t.rotation.normalize();
    (t.translation.to_array(), [q.x, q.y, q.z, q.w])
}

/// The get-up clips of one body.
pub struct Clips {
    own: own::Clips,
}

/// One get-up under way.
pub struct Rise {
    rise: own::Rise,
    /// The clip's length, seconds.
    pub seconds: f32,
    /// 0 from its front, 1 from its back.
    pub clip: usize,
    /// The height of the floor the body lies on.
    pub floor: f32,
}

/// How long the pose the body lay in takes to give way to the clip, seconds (the playroom's own time for it).
const BLEND: f32 = 0.6;

impl Clips {
    /// For a body whose 21 parts stand at `stand` (world, metres; the floor at height 0), with each part's joint to
    /// its parent at `pivots`, its parent in `parents` (-1 the root) and its shape in `shape` (radius, half length,
    /// a box's half extents or none).
    pub fn new(stand: &[(V3, Q)], pivots: &[V3], parents: &[i32], shape: &[(f32, f32, Option<V3>)]) -> Result<Clips, String> {
        let stand: Vec<Transform> = stand.iter().map(transform).collect();
        let pivots: Vec<Vec3> = pivots.iter().map(|p| Vec3::from_array(*p)).collect();
        let parents: Vec<Option<usize>> = parents.iter().map(|&p| (p >= 0).then_some(p as usize)).collect();
        if parents.iter().enumerate().any(|(k, p)| p.is_some_and(|p| p >= k)) || parents.first() != Some(&None) {
            return Err("the engine's parts are not parents first".into());
        }
        let shape: Vec<(f32, f32, Option<Vec3>)> = shape.iter().map(|s| (s.0, s.1, s.2.map(Vec3::from_array))).collect();
        let front = include_str!(concat!(env!("CARGO_MANIFEST_DIR"), "/../upstream/crates/delirium-room/src/getup-front-kimodo.txt"));
        let back = include_str!(concat!(env!("CARGO_MANIFEST_DIR"), "/../upstream/crates/delirium-room/src/getup-back-kimodo.txt"));
        match own::clips_for(&stand, &pivots, &parents, &shape, front, back) {
            Some(own) => Ok(Clips { own }),
            None => Err("the body has no hips to lay the get-up clips on".to_string()),
        }
    }

    /// Starts a get-up for the body lying with its 21 parts at `lay` (world): the clip that fits how it lies, turned
    /// and put where it lies, on the floor under its lowest part.
    pub fn start(&self, lay: &[(V3, Q)], floor: Option<f32>) -> Rise {
        let mut rise = self.own.start(lay.iter().map(transform).collect());
        if let Some(z) = floor { rise.body.translation.z = z + 1.0; }
        // The playroom puts a clip's floor a metre under its body's origin.
        Rise { seconds: own::length(&self.own, &rise), clip: rise.clip, floor: rise.body.translation.z - 1.0, rise }
    }

    /// The 21 parts' frames `t` seconds into the get-up, or none once the clip is over: the clip's pose now, and
    /// over its first moments each part on its way there from where it lay.
    pub fn frames(&self, rise: &mut Rise, t: f32) -> Option<Vec<(V3, Q)>> {
        let t = t.max(0.0);
        rise.rise.t = t;
        if !(t <= rise.seconds) {
            return None;
        }
        let now = self.own.place(&self.own.pose(rise.rise.clip, t / rise.seconds.max(1e-3)), rise.rise.body);
        let k = (t / BLEND).min(1.0);
        let k = k * k * (3.0 - 2.0 * k);
        Some(
            now.iter()
                .zip(&rise.rise.lay)
                .map(|(to, from)| frame(&Transform::from_translation(from.translation.lerp(to.translation, k)).with_rotation(from.rotation.slerp(to.rotation, k))))
                .collect(),
        )
    }

    /// The parts' frames at the clip's end: the body standing.
    pub fn end(&self, rise: &Rise) -> Vec<(V3, Q)> {
        self.own.end(&rise.rise).iter().map(frame).collect()
    }
}
