//! gmsv_mmdhl_active_<platform>.dll: Delirium Physics for the Model Hotloader's active ragdolls (ADR 0303).
//!
//! `require('mmdhl_active')` gives the global table `nldelirium`. Its functions take and give Source's units (inches,
//! degrees, QAngles in pitch, yaw, roll) and return `false, text` for a problem instead of raising a Lua error. A
//! fault inside the engine (a Rust panic) is caught here: it ends the call, or the one body being stepped, and
//! never the game. The Lua that calls it is the Model Hotloader's `mmdhl/active.lua`.

pub mod bridge;
pub mod getup;
pub mod lua;
pub mod math;

use bridge::{BODIES, BodyOptions, Bone, Engine, Frame, Ground, STATE};
use lua::{Stack, State, Value};
use math::*;
use std::ffi::c_int;
use std::sync::Mutex;
use std::sync::atomic::{AtomicU32, Ordering};

static ENGINE: Mutex<Option<Engine>> = Mutex::new(None);
static FAULTS: AtomicU32 = AtomicU32::new(0);

type Reply = Result<Vec<Value>, String>;

fn fault_text(payload: &(dyn std::any::Any + Send)) -> String {
    payload.downcast_ref::<&str>().map(|s| s.to_string()).or_else(|| payload.downcast_ref::<String>().cloned()).unwrap_or_else(|| "no message".into())
}

fn call(l: State, f: fn(&Stack, &mut Option<Engine>) -> Reply) -> c_int {
    let Some(api) = lua::api() else { return 0 };
    let stack = Stack { lua: l, api, top: unsafe { (api.gettop)(l) } };
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        let mut guard = ENGINE.lock().unwrap_or_else(|e| e.into_inner());
        f(&stack, &mut guard)
    }));
    let reply = result.unwrap_or_else(|p| {
        FAULTS.fetch_add(1, Ordering::Relaxed);
        Err(format!("a fault inside the engine: {}", fault_text(p.as_ref())))
    });
    match reply {
        Ok(values) => stack.push(&values),
        Err(why) => stack.push(&[Value::Bool(false), Value::Text(why)]),
    }
}

fn open(e: &mut Option<Engine>) -> Result<&mut Engine, String> {
    e.as_mut().ok_or_else(|| "the engine is not open".to_string())
}

fn yes() -> Reply {
    Ok(vec![Value::Bool(true)])
}

fn metres(v: [f32; 3]) -> [f32; 3] {
    scale(v, INCH)
}

fn inches(v: [f32; 3]) -> [f32; 3] {
    scale(v, 1.0 / INCH)
}

/// 18 bodies as Lua gives them: x, y, z in inches and pitch, yaw, roll in degrees each.
fn frames(values: &[f32]) -> Result<Vec<Frame>, String> {
    if values.len() != BODIES * 6 {
        return Err(format!("{} numbers for 18 bodies, 6 each", values.len()));
    }
    Ok(values.chunks(6).map(|c| (metres([c[0], c[1], c[2]]), angles_quat(c[3], c[4], c[5]))).collect())
}

fn whole(values: &[f32], what: &str) -> Result<Vec<i32>, String> {
    values.iter().map(|v| if v.fract() == 0.0 && v.abs() < 1e6 { Ok(*v as i32) } else { Err(format!("{what} must be whole numbers")) }).collect()
}

fn f_open(s: &Stack, e: &mut Option<Engine>) -> Reply {
    if e.is_none() {
        let dir = if s.given(1) { Some(s.text(1)?) } else { None };
        *e = Some(Engine::open(dir.as_deref())?);
    }
    let engine = open(e)?;
    Ok(vec![Value::Bool(true), Value::Number(engine.missing as f64), Value::Number(Engine::version() as f64)])
}

fn f_close(_: &Stack, e: &mut Option<Engine>) -> Reply {
    *e = None;
    yes()
}

/// Info() -> open, actors, bodies, faults caught, threads (0 before two bodies were ever due a step at once, 1 when
/// bodies are stepped one after another).
fn f_info(_: &Stack, e: &mut Option<Engine>) -> Reply {
    let (actors, bodies) = e.as_ref().map_or((0, 0), |e| (e.actor_count(), e.body_count()));
    Ok(vec![Value::Bool(e.is_some()), Value::Number(actors as f64), Value::Number(bodies as f64), Value::Number(FAULTS.load(Ordering::Relaxed) as f64),
            Value::Number(bridge::threads() as f64)])
}

/// Switches(step limit, head shots kill, fire reaction, side by side, planted feet): the engine's own three, whether
/// two or more bodies due a step are stepped on threads of their own, and whether a standing body's feet are kept
/// from creeping (the last two given only to turn them off or on again).
fn f_switches(s: &Stack, e: &mut Option<Engine>) -> Reply {
    Engine::set_switches(s.flag(1), s.flag(2), s.flag(3));
    if let (Some(e), true) = (e.as_mut(), s.given(4)) {
        e.side_by_side = s.flag(4);
    }
    if s.given(5) {
        Engine::set_plant(s.flag(5));
    }
    yes()
}

/// Body(parents, positions, rotations, parts, joints, physics, size, weight, neck, head_raise, head_grow, drop, left elbow limits or nil, right elbow limits or nil)
fn f_body(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let parents = whole(&s.numbers(1, 512)?, "parents")?;
    let n = parents.len();
    let positions = s.numbers(2, 512 * 3)?;
    let rotations = s.numbers(3, 512 * 4)?;
    let parts = whole(&s.numbers(4, 512)?, "parts")?;
    let joints = whole(&s.numbers(5, 512)?, "joints")?;
    let physics = whole(&s.numbers(6, 512)?, "bodies")?;
    if positions.len() != n * 3 || rotations.len() != n * 4 || parts.len() != n || joints.len() != n || physics.len() != n {
        return Err("the skeleton's tables differ in length".into());
    }
    let bones = (0..n)
        .map(|b| Bone {
            parent: parents[b],
            pos: metres([positions[b * 3], positions[b * 3 + 1], positions[b * 3 + 2]]),
            rot: qnorm([rotations[b * 4], rotations[b * 4 + 1], rotations[b * 4 + 2], rotations[b * 4 + 3]]),
            part: parts[b],
            joint: joints[b],
            physics: physics[b],
        })
        .collect();
    let elbow = |index| -> Result<Option<bridge::JointLimits>, String> {
        if !s.given(index) { return Ok(None); }
        let v = s.numbers(index, 6)?;
        let [x, y, z, a, b, c] = v[..] else { return Err("six elbow limits expected".into()) };
        Ok(Some(bridge::JointLimits { lower: [x, y, z], upper: [a, b, c] }))
    };
    let options = BodyOptions {
        size_mode: if s.given(7) { s.int(7)?.clamp(0, 2) } else { 2 },
        weight: s.float_or(8, 0.0)?,
        neck: s.float_or(9, 1.0)?,
        head_raise: s.float_or(10, 0.0)? * INCH,
        head_grow: s.float_or(11, 1.0)?,
        drop: s.float_or(12, 0.0)? * INCH,
        elbows: [elbow(13)?, elbow(14)?],
    };
    let (id, scale, weight, low) = open(e)?.create_body(bones, options)?;
    Ok(vec![Value::Number(id as f64), Value::Number(scale as f64), Value::Number(weight as f64), Value::Number((low / INCH) as f64)])
}

fn f_free_body(s: &Stack, e: &mut Option<Engine>) -> Reply {
    Ok(vec![Value::Bool(open(e)?.destroy_body(s.id(1)?))])
}

/// Spawn(body, now, before or nil, dt, seed)
fn f_spawn(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let body = s.id(1)?;
    let now = frames(&s.numbers(2, BODIES * 6)?)?;
    let before = if s.given(3) { Some((frames(&s.numbers(3, BODIES * 6)?)?, s.float(4)?)) } else { None };
    let seed = s.float_or(5, 0.3)?;
    let id = open(e)?.spawn(body, &now, before.as_ref().map(|(f, dt)| (f.as_slice(), *dt)), seed)?;
    Ok(vec![Value::Number(id as f64)])
}

fn f_free(s: &Stack, e: &mut Option<Engine>) -> Reply {
    Ok(vec![Value::Bool(open(e)?.destroy(s.id(1)?))])
}

/// Renew(id, pose or nil, seed): a fresh agent for the actor, in its world: at rest in `pose` (the 18 bodies, as
/// Spawn's `now`), or with none in the pose and the motion the body has now. Its tasks, leashes and health end.
fn f_renew(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let id = s.id(1)?;
    let pose = if s.given(2) { Some(frames(&s.numbers(2, BODIES * 6)?)?) } else { None };
    open(e)?.renew(id, s.float_or(3, 0.4)?, pose.as_deref())?;
    yes()
}

/// World(id, fx, fy, fz, fhalf, x0, y0, cell, nx, ny, heights): a floor (fhalf over 0) and a patch of ground
/// (nx over 0), in inches.
fn f_world(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let id = s.id(1)?;
    let half = s.float_or(5, 0.0)?;
    let floor = if half > 0.0 { Some([s.float(2)? * INCH, s.float(3)? * INCH, s.float(4)? * INCH, half * INCH]) } else { None };
    let nx = if s.given(9) { s.int(9)?.max(0) as usize } else { 0 };
    let heights: Vec<f32>;
    let ground = if nx > 0 {
        let ny = s.int(10)?.max(0) as usize;
        heights = s.numbers(11, 256 * 256)?.iter().map(|h| h * INCH).collect();
        Some(Ground { x0: s.float(6)? * INCH, y0: s.float(7)? * INCH, cell: s.float(8)? * INCH, nx, ny, heights: &heights })
    } else {
        None
    };
    let triangles = open(e)?.set_world(id, floor, ground)?;
    Ok(vec![Value::Number(triangles as f64)])
}

/// Boxes(id, flat): 16 numbers a box: centre (in), angles (deg), half size (in), velocity (in/s), spin (deg/s,
/// world axes), kind (0 a vehicle, 1 an object, +16 a player's).
fn f_boxes(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let id = s.id(1)?;
    let flat = if s.given(2) { s.numbers(2, 64 * 16)? } else { vec![] };
    if flat.len() % 16 != 0 {
        return Err("16 numbers a box".into());
    }
    let count = flat.len() / 16;
    let (mut boxes, mut kinds, mut spins) = (Vec::with_capacity(count * 13), Vec::with_capacity(count), Vec::with_capacity(count * 3));
    let rad = std::f32::consts::PI / 180.0;
    for b in flat.chunks(16) {
        let q = angles_quat(b[3], b[4], b[5]);
        boxes.extend_from_slice(&metres([b[0], b[1], b[2]]));
        boxes.extend_from_slice(&q);
        boxes.extend_from_slice(&metres([b[6].abs(), b[7].abs(), b[8].abs()]));
        boxes.extend_from_slice(&metres([b[9], b[10], b[11]]));
        spins.extend_from_slice(&[b[12] * rad, b[13] * rad, b[14] * rad]);
        let kind = b[15] as i32;
        kinds.push(if matches!(kind & !16, 0 | 1 | 3) { kind } else { 1 });
    }
    open(e)?.set_boxes(id, &boxes, &kinds, &spins)?;
    yes()
}

fn f_step(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let dt = s.float(1)?;
    Ok(vec![Value::Number(open(e)?.step(dt) as f64)])
}

/// Pose(id, out): out[1..108], x, y, z (in) and pitch, yaw, roll (deg) of each body.
fn f_pose(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let Some(pose) = open(e)?.pose(s.id(1)?) else { return Err("no such actor".into()) };
    let mut out = [0.0f32; BODIES * 6];
    for (i, f) in pose.iter().enumerate() {
        out[i * 6..i * 6 + 3].copy_from_slice(&inches(f.0));
        out[i * 6 + 3..i * 6 + 6].copy_from_slice(&quat_angles(f.1));
    }
    s.fill(2, &out)?;
    yes()
}

/// Motion(id, out): out[1..108], velocity (in/s) and spin (deg/s, world axes) of each body.
fn f_motion(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let Some(motion) = open(e)?.motion(s.id(1)?) else { return Err("no such actor".into()) };
    let mut out = [0.0f32; BODIES * 6];
    let deg = 180.0 / std::f32::consts::PI;
    for (i, m) in motion.iter().enumerate() {
        out[i * 6..i * 6 + 3].copy_from_slice(&inches(m.0));
        out[i * 6 + 3..i * 6 + 6].copy_from_slice(&scale(m.1, deg));
    }
    s.fill(2, &out)?;
    yes()
}

/// State(id, out, get_up_after): out[1..35]:
///  1 balancing, 2 fallen, 3 settled, 4 relaxing, 5 catching its fall, 6 rolled up, 7 awake, 8 dead, 9 a task runs,
///  10 seconds lying still, 11 lying face up, 12-14 the way from hips to head on the ground, 15-17 centre of mass
///  (in), 18-20 its velocity (in/s), 21 mass (kg), 22 kinetic energy, 23 burning, 24 in water, 25 has a stance,
///  26-28 the stance (in), 29 a dead body at rest, 30 shocked, 31 jumping, 32 stopped by a fault, 33 steps run,
///  34 due to get up, 35 its get-up (0 none, 1 under way, 2 over: it stands held in the clip's last pose).
fn f_state(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let after = s.float_or(3, 0.0)?;
    let Some(mut state) = open(e)?.state(s.id(1)?, after) else { return Err("no such actor".into()) };
    for range in [14..17, 17..20, 25..28] {
        for v in &mut state[range] {
            *v /= INCH;
        }
    }
    debug_assert_eq!(state.len(), STATE);
    s.fill(2, &state)?;
    yes()
}

fn f_events(s: &Stack, e: &mut Option<Engine>) -> Reply {
    Ok(vec![Value::Texts(open(e)?.events(s.id(1)?))])
}

fn f_broken(s: &Stack, e: &mut Option<Engine>) -> Reply {
    Ok(vec![open(e)?.broken(s.id(1)?).map_or(Value::Nil, Value::Text)])
}

fn f_send(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let n = open(e)?.send(s.id(1)?, &s.text(2)?)?;
    Ok(vec![Value::Number(n as f64)])
}

/// Shot(id, fx, fy, fz, dx, dy, dz, health, push, set, force) -> the part hit
fn f_shot(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let set = if s.given(10) { s.text(10)? } else { "*".to_string() };
    let part = open(e)?.shot(s.id(1)?, metres(s.vector(2)?), s.vector(5)?, s.float(8)?, s.float_or(9, 0.0)?, &set, s.float_or(11, 0.0)?)?;
    Ok(vec![Value::Number(part as f64)])
}

fn f_push(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.push(s.id(1)?, metres(s.vector(2)?), s.vector(5)?)?;
    yes()
}

fn f_velocity(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.add_velocity(s.id(1)?, metres(s.vector(2)?))?;
    yes()
}

fn f_explosion(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.explosion(s.id(1)?, metres(s.vector(2)?), s.float(5)? * INCH, s.float(6)? * INCH)?;
    yes()
}

fn f_melee(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.melee(s.id(1)?, metres(s.vector(2)?), s.vector(5)?, metres(s.vector(8)?), s.flag(11))?;
    yes()
}

fn f_flinch(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.flinch(s.id(1)?, metres(s.vector(2)?))?;
    yes()
}

fn f_fire(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.fire(s.id(1)?, s.flag(2), s.float_or(3, 100.0)?)?;
    yes()
}

fn f_tase(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.tase(s.id(1)?, s.float(2)?)?;
    yes()
}

fn f_balance(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let look = if s.given(2) { Some(metres(s.vector(2)?)) } else { None };
    open(e)?.balance(s.id(1)?, look)?;
    yes()
}

fn f_catch_fall(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.catch_fall(s.id(1)?)?;
    yes()
}

fn f_high_fall(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.high_fall(s.id(1)?)?;
    yes()
}

fn f_relax(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.relax(s.id(1)?, s.float_or(2, -1.0)?, s.float_or(3, -1.0)?)?;
    yes()
}

fn f_dead(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.set_dead(s.id(1)?, s.flag(2))?;
    yes()
}

fn f_stop_task(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.stop_task(s.id(1)?)?;
    yes()
}

fn f_strength(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.set_strength(s.id(1)?, s.float(2)?)?;
    yes()
}

fn f_reactions(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.set_reactions(s.id(1)?, s.int(2)?)?;
    yes()
}

fn f_override(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.set_override(s.id(1)?, &s.text(2)?, &s.text(3)?, s.float(4)?)?;
    yes()
}

fn f_hold(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.hold(s.id(1)?, &s.text(2)?, s.float(3)?, s.float_or(4, 1.0)?, s.float_or(5, 0.0)?)?;
    yes()
}

/// Zero(id, out): the agent's zero pose (ADR 0325), three angles (radians) for each of its joints into out[1..];
/// returns how many joints.
fn f_zero(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let zero = open(e)?.zero_angles(s.id(1)?, &[])?;
    let flat: Vec<f32> = zero.iter().flatten().copied().collect();
    s.fill(2, &flat)?;
    Ok(vec![Value::Number(zero.len() as f64)])
}

/// RestArms(id[, out, ahead, elbow]): the arms' zero pose made a person's at rest (degrees; the module's own by
/// default, which every agent made upright already has); returns how many joints it set.
fn f_rest_arms(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let id = s.id(1)?;
    let n = open(e)?.rest_arms(id, s.float_or(2, bridge::REST_OUT)?, s.float_or(3, bridge::REST_AHEAD)?, s.float_or(4, bridge::REST_ELBOW)?)?;
    Ok(vec![Value::Number(n as f64)])
}

/// ElbowFloor(id[, degrees]): the least the agent's elbows are aimed bent (the module's own by default, which every
/// agent made upright already has; 0 lets the engine straighten them).
fn f_elbow_floor(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.elbow_floor(s.id(1)?, s.float_or(2, bridge::REST_FLOOR)?)?;
    yes()
}

fn f_follow(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.follow(s.id(1)?, &s.text(2)?, s.float(3)?)?;
    yes()
}

fn f_incoming(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let id = s.id(1)?;
    if s.given(2) {
        let f = frames(&s.numbers(2, BODIES * 6)?)?;
        open(e)?.incoming(id, Some(&f))?;
    } else {
        open(e)?.incoming(id, None)?;
    }
    yes()
}

fn f_rise(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.muscle_rise(s.id(1)?, s.flag(2), s.float_or(3, -1.0)?)?;
    yes()
}

/// Leash(id, part, ax, ay, az, bx, by, bz, length): the point a (on the part) kept within `length` of b.
fn f_leash(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let at = if s.given(3) { Some(metres(s.vector(3)?)) } else { None };
    let anchor = if s.given(6) { Some(metres(s.vector(6)?)) } else { None };
    open(e)?.leash(s.id(1)?, s.int(2)?, at, anchor, s.float_or(9, 0.0)? * INCH)?;
    yes()
}

fn f_unleash(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.unleash(s.id(1)?, if s.given(2) { s.int(2)? } else { -1 })?;
    yes()
}

fn f_nearest_part(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let part = open(e)?.nearest_part(s.id(1)?, metres(s.vector(2)?))?;
    Ok(vec![Value::Number(part as f64)])
}

fn f_water(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let level = if s.given(2) { Some(s.float(2)? * INCH) } else { None };
    open(e)?.set_water(s.id(1)?, level)?;
    yes()
}

fn f_diagnose(s: &Stack, e: &mut Option<Engine>) -> Reply {
    Ok(vec![Value::Text(open(e)?.diagnose(s.id(1)?)?)])
}

/// Masses(body, out): out[1..18], the kilograms of each of the body's 18 colliders.
fn f_masses(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let Some(masses) = open(e)?.masses(s.id(1)?) else { return Err("no such body".into()) };
    s.fill(2, &masses)?;
    yes()
}

/// Centres(id, flat): 54 numbers, each collider's centre of mass in its own frame (in).
fn f_centres(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let flat = s.numbers(2, BODIES * 3)?;
    if flat.len() != BODIES * 3 {
        return Err("3 numbers for each of 18 colliders".into());
    }
    let mut centres = [[0.0f32; 3]; BODIES];
    for (i, c) in flat.chunks(3).enumerate() {
        centres[i] = metres([c[0], c[1], c[2]]);
    }
    open(e)?.set_centres(s.id(1)?, centres)?;
    yes()
}

/// Feel(id, flat, gate, turn gate) -> the impulses' sum (N s), the collider that got the most (0..17, or -1).
/// flat: 12 numbers a collider: x, y, z (in), pitch, yaw, roll (deg), its velocity (in/s) and its spin in its own axes
/// (deg/s), as PhysObj's GetPos, GetAngles, GetVelocity and GetAngleVelocity give them after the game's step. The
/// gates: the least change of velocity (in/s, 2 when left out) and of spin (deg/s, 20) that counts.
fn f_feel(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let id = s.id(1)?;
    let flat = s.numbers(2, BODIES * 12)?;
    if flat.len() != BODIES * 12 {
        return Err("12 numbers for each of 18 colliders".into());
    }
    let rad = std::f32::consts::PI / 180.0;
    let seen = flat
        .chunks(12)
        .map(|c| {
            let rot = angles_quat(c[3], c[4], c[5]);
            bridge::Seen { pos: metres([c[0], c[1], c[2]]), rot, vel: metres([c[6], c[7], c[8]]), spin: qrot(rot, [c[9] * rad, c[10] * rad, c[11] * rad]) }
        })
        .collect();
    let (total, which) = open(e)?.feel(id, seen, s.float_or(3, 2.0)?.max(0.0) * INCH, s.float_or(4, 20.0)?.max(0.0) * rad)?;
    Ok(vec![Value::Number(total as f64), Value::Number(which as f64)])
}

/// Drive(id, out, dt, target or nil, most speed, far): out[1..126], 7 numbers a collider: the velocity to give its
/// centre of mass (in/s), the spin in its own axes (deg/s), and 1 when it is to be put at its place instead (then
/// the six are 0). target: 108 numbers as Pose gives them (a pose the caller blends), or nil for the actor's own.
/// most speed in/s (800 when left out), far in inches (10).
fn f_drive(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let id = s.id(1)?;
    let dt = s.float(3)?;
    let target = if s.given(4) { Some(frames(&s.numbers(4, BODIES * 6)?)?) } else { None };
    let sent = open(e)?.drive(id, dt, target.as_deref(), s.float_or(5, 800.0)? * INCH, s.float_or(6, 10.0)? * INCH)?;
    let deg = 180.0 / std::f32::consts::PI;
    let mut out = [0.0f32; BODIES * 7];
    for (i, c) in sent.iter().enumerate() {
        out[i * 7..i * 7 + 3].copy_from_slice(&inches([c[0], c[1], c[2]]));
        out[i * 7 + 3..i * 7 + 6].copy_from_slice(&[c[3] * deg, c[4] * deg, c[5] * deg]);
        out[i * 7 + 6] = c[6];
    }
    s.fill(2, &out)?;
    yes()
}

/// The game's 18 bodies as Lua reads them: 12 numbers each, x, y, z (in), pitch, yaw, roll (deg), the velocity of the
/// centre of mass (in/s) and the spin in the body's own axes (deg/s): PhysObj's GetPos, GetAngles, GetVelocity and
/// GetAngleVelocity.
fn seen(flat: &[f32]) -> Result<Vec<bridge::Seen>, String> {
    if flat.len() != BODIES * 12 {
        return Err("12 numbers for each of 18 bodies".into());
    }
    let rad = std::f32::consts::PI / 180.0;
    Ok(flat
        .chunks(12)
        .map(|c| {
            let rot = angles_quat(c[3], c[4], c[5]);
            bridge::Seen { pos: metres([c[0], c[1], c[2]]), rot, vel: metres([c[6], c[7], c[8]]), spin: qrot(rot, [c[9] * rad, c[10] * rad, c[11] * rad]) }
        })
        .collect())
}

/// Host(id, on [, part mask]): transfer the body; a mask also delegates contact pairs between its parts
/// to the host and returns the remaining engine pair count. A repeated two-argument call keeps the current mask.
fn f_host(s: &Stack, e: &mut Option<Engine>) -> Reply {
    if !s.given(3) {
        open(e)?.host(s.id(1)?, s.flag(2))?;
        return yes();
    }
    let mask = u32::try_from(s.int(3)?).map_err(|_| "negative host contact mask")?;
    let pairs = open(e)?.host_contacts(s.id(1)?, s.flag(2), mask)?;
    Ok(vec![Value::Bool(true), Value::Number(pairs as f64)])
}

fn f_leg_contacts(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let count = open(e)?.leg_contacts(s.id(1)?, s.flag(2))?;
    Ok(vec![Value::Bool(true), Value::Number(count as f64)])
}

fn f_accept_lead(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let values = s.numbers(2, BODIES * 7)?;
    if values.len() != BODIES * 7 { return Err("expected the 18 motor commands".into()); }
    let mut commands = [[0.0; 7]; BODIES];
    for (i, c) in values.chunks_exact(7).enumerate() {
        commands[i] = [c[0] * INCH, c[1] * INCH, c[2] * INCH,
                       c[3].to_radians(), c[4].to_radians(), c[5].to_radians(), c[6]];
    }
    open(e)?.accept_lead(s.id(1)?, &commands)?;
    yes()
}

fn f_hosted(s: &Stack, e: &mut Option<Engine>) -> Reply {
    Ok(vec![Value::Bool(open(e)?.hosted(s.id(1)?))])
}

/// Seated(id) -> how far the engine has a hosted body under where the game has it (in), what the game's physics
/// takes of late from the left and the right foot's way down (in/s), and for how many steps it has held one up
/// (bridge.rs's sync says what the seat is). Nothing for an actor that is not there.
fn f_seated(s: &Stack, e: &mut Option<Engine>) -> Reply {
    Ok(match open(e)?.seated(s.id(1)?) {
        Some((seat, hold, steps, _)) => vec![Value::Number((seat / INCH) as f64), Value::Number((hold[0] / INCH) as f64), Value::Number((hold[1] / INCH) as f64), Value::Number(steps as f64)],
        None => vec![],
    })
}

/// Observe(id, flat): absolute Source frames and velocities while a held or frozen joint carries the body.
fn f_observe(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.observe(s.id(1)?, seen(&s.numbers(2, BODIES * 12)?)?)?;
    yes()
}

/// Sync(id, flat, weight, gate, turn gate, same place, same turn) -> the changes of momentum the game's physics made
/// (N s), the body that got the most (0..17, or -1), how far the furthest body ended from where the engine has it
/// (in). flat: the game's 18 bodies (216 numbers, as Feel's); weight: over 0 the engine takes them (a hosted actor),
/// 0 only looks; the gates: the least change of velocity (in/s, 2 when left out) and of spin (deg/s, 20) that
/// counts; same place (in, 0.02) and same turn (deg, 0.1): a body that near where it was sent is where it was sent.
fn f_sync(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let id = s.id(1)?;
    let bodies = seen(&s.numbers(2, BODIES * 12)?)?;
    let rad = std::f32::consts::PI / 180.0;
    let observed = if s.given(8) { u32::try_from(s.int(8)?).map_err(|_| "negative body observation mask")? } else { 0 };
    let angular = if s.given(9) { u32::try_from(s.int(9)?).map_err(|_| "negative angular observation mask")? } else { 0 };
    let (total, which, far) = open(e)?.sync_motors(id, bodies, s.float_or(3, 1.0)?, s.float_or(4, 2.0)?.max(0.0) * INCH, s.float_or(5, 20.0)?.max(0.0) * rad,
                                              s.float_or(6, 0.02)?.max(0.0) * INCH, s.float_or(7, 0.1)?.max(0.0) * rad, observed, angular)?;
    Ok(vec![Value::Number(total as f64), Value::Number(which as f64), Value::Number((far / INCH) as f64)])
}

/// Lead(id, out, dt, target or nil, most speed, most spin, closing speed, settling spin): out[1..126], 7 numbers a
/// body: the velocity to give its centre of mass (in/s), the spin in its own axes (deg/s), and 1 when the game
/// never showed the body (the six are 0: Sync first). target: 108 numbers as Pose gives them, or nil for the
/// actor's own. most speed in/s for the hips (1200 when left out), most spin deg/s (2400); closing speed in/s
/// (30): the most at which a joint the game has let come apart is drawn together and a hosted actor's hips are
/// put right; settling spin deg/s (360): the most at which a hosted actor's body is turned to where the engine
/// put its pose right, over the motion it had. Every other body's velocity is its joint's.
fn f_lead(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let id = s.id(1)?;
    let dt = s.float(3)?;
    let target = if s.given(4) { Some(frames(&s.numbers(4, BODIES * 6)?)?) } else { None };
    let rad = std::f32::consts::PI / 180.0;
    let mut motors = Vec::new();
    if s.given(9) {
        let flat = s.numbers(9, BODIES * 5)?;
        if flat.len() % 5 != 0 { return Err("expected body, local spin x/y/z and weight per motor".into()); }
        for c in flat.chunks_exact(5) {
            if c[0].fract() != 0.0 || !(0.0..BODIES as f32).contains(&c[0]) { return Err("unknown motor body".into()); }
            motors.push((c[0] as usize, [c[1] * rad, c[2] * rad, c[3] * rad], c[4]));
        }
    }
    let sent = open(e)?.lead_guided(id, dt, target.as_deref(), s.float_or(5, 1200.0)? * INCH, s.float_or(6, 2400.0)? * rad, s.float_or(7, 30.0)?.max(0.0) * INCH,
                                    s.float_or(8, 360.0)?.max(0.0) * rad, &motors)?;
    let deg = 180.0 / std::f32::consts::PI;
    let mut out = [0.0f32; BODIES * 7];
    for (i, c) in sent.iter().enumerate() {
        out[i * 7..i * 7 + 3].copy_from_slice(&inches([c[0], c[1], c[2]]));
        out[i * 7 + 3..i * 7 + 6].copy_from_slice(&[c[3] * deg, c[4] * deg, c[5] * deg]);
        out[i * 7 + 6] = c[6];
    }
    s.fill(2, &out)?;
    yes()
}

/// Drag(id, tx, ty, tz, part or nil, ax, ay, az or nil, stiffness, most) -> the part pulled. Pulls a part toward
/// the target (in) from now on: the part given, or the one nearest the point a (in), or the one already pulled; the
/// point pulled is a, or the part's middle. stiffness N/m (1500 when left out) and most N (1500), for a body of the
/// engine's own weight.
fn f_drag(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let id = s.id(1)?;
    let target = metres(s.vector(2)?);
    let part = if s.given(5) { Some(s.int(5)?) } else { None };
    let at = if s.given(6) { Some(metres(s.vector(6)?)) } else { None };
    let part = open(e)?.drag(id, target, part, at, s.float_or(9, 1500.0)?, s.float_or(10, 1500.0)?)?;
    Ok(vec![Value::Number(part as f64)])
}

fn f_undrag(s: &Stack, e: &mut Option<Engine>) -> Reply {
    Ok(vec![Value::Bool(open(e)?.undrag(s.id(1)?))])
}

/// GetUp(id, lying or nil, traced floor in inches or nil) -> the get-up's seconds, 0 from its front or 1 from its back. The body gets up by the
/// engine's playroom's clip for how it lies (lying: the 18 bodies as the game has them now, 108 numbers as Spawn's;
/// nil: as the agent has them); State's 35th number says when it is over. Renew then gives it a fresh agent.
fn f_get_up(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let id = s.id(1)?;
    let lying = if s.given(2) { Some(frames(&s.numbers(2, BODIES * 6)?)?) } else { None };
    let floor = if s.given(3) { Some(s.float(3)? * INCH) } else { None };
    let (seconds, clip) = open(e)?.get_up_on(id, lying.as_deref(), floor)?;
    Ok(vec![Value::Number(seconds as f64), Value::Number(clip as f64)])
}

/// GetUpStop(id) -> whether a get-up was under way: the body is its physics' again where it is.
fn f_get_up_stop(s: &Stack, e: &mut Option<Engine>) -> Reply {
    Ok(vec![Value::Bool(open(e)?.get_up_stop(s.id(1)?))])
}

/// GetUpPace(id[, pace]) -> how far into its get-up's clip a body is and how long that is, in the clip's seconds; nothing
/// when it is not getting up. pace: the clip's seconds in one of the game's from now on (1 as it was made, 0 a pause,
/// down to -1 back the way it came, up to 3); left out, it goes on as it does.
fn f_get_up_pace(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let id = s.id(1)?;
    let pace = if s.given(2) { Some(s.float(2)?) } else { None };
    Ok(match open(e)?.get_up_pace(id, pace)? {
        Some((t, seconds)) => vec![Value::Number(t as f64), Value::Number(seconds as f64)],
        None => vec![],
    })
}

/// Pause(id, on) -> whether it was paused before: an actor the steps leave out until it is told otherwise (its host moves
/// the body itself for a while). A body that was moved meanwhile goes on with a fresh agent in its pose (Renew) or a
/// get-up from it (GetUp); both end the pause.
fn f_pause(s: &Stack, e: &mut Option<Engine>) -> Reply {
    Ok(vec![Value::Bool(open(e)?.pause(s.id(1)?, s.flag(2))?)])
}

/// Thrown(id, ax, ay, az, vx, vy, vz, look, avoid): something coming at it from a (in) at v (in/s).
fn f_thrown(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.thrown_at(s.id(1)?, metres(s.vector(2)?), metres(s.vector(5)?), s.flag(8), s.flag(9))?;
    yes()
}

/// Near(id, fx, fy, fz, dx, dy, dz) -> whether it was near enough to react: a shot from f (in) along d that passed
/// the actor by.
fn f_near(s: &Stack, e: &mut Option<Engine>) -> Reply {
    Ok(vec![Value::Bool(open(e)?.near_miss(s.id(1)?, metres(s.vector(2)?), s.vector(5)?)?)])
}

/// FallDown(id, heading) -> whether it began: the engine's staged fall, the way `heading` picks: 0 to 1 of a turn
/// in the world's own axes, whichever way the actor faces (0 is -y, a quarter +x, a half +y); left out or negative,
/// any way.
fn f_fall_down(s: &Stack, e: &mut Option<Engine>) -> Reply {
    Ok(vec![Value::Bool(open(e)?.fall_down(s.id(1)?, s.float_or(2, -1.0)?)?)])
}

/// Ease(id) -> the seconds the actor's takeover ease lasts in all, and has left (0, 0 with none).
fn f_ease(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let (span, left) = open(e)?.ease(s.id(1)?);
    Ok(vec![Value::Number(span as f64), Value::Number(left as f64)])
}

/// Attacker(id, places or nil, armed): who the actor is up against: 12 numbers, the attacker's hips, spine, chest
/// and head (in), or nil for no one. It looks at the head; armed, it points the gun in its hand there.
fn f_attacker(s: &Stack, e: &mut Option<Engine>) -> Reply {
    let id = s.id(1)?;
    let bones = if s.given(2) {
        let v = s.numbers(2, 12)?;
        if v.len() != 12 {
            return Err("an attacker is 12 numbers".into());
        }
        Some(std::array::from_fn(|k| metres([v[k * 3], v[k * 3 + 1], v[k * 3 + 2]])))
    } else {
        None
    };
    open(e)?.set_attacker(id, bones, s.flag(3))?;
    yes()
}

/// GunReady(id) -> whether the gun the actor points at its attacker would fire now (true once a shot).
fn f_gun_ready(s: &Stack, e: &mut Option<Engine>) -> Reply {
    Ok(vec![Value::Bool(open(e)?.gun_ready(s.id(1)?)?)])
}

/// Dive(id, gap): shot at again within `gap` seconds of a shot that passed it by, it dives aside (0: never).
fn f_dive(s: &Stack, e: &mut Option<Engine>) -> Reply {
    open(e)?.set_dive(s.id(1)?, s.float_or(2, 0.0)?)?;
    yes()
}

macro_rules! exported {
    ($($lua:literal => $shim:ident => $f:ident),* $(,)?) => {
        $(unsafe extern "C-unwind" fn $shim(l: State) -> c_int { call(l, $f) })*
        const FUNCTIONS: &[(&std::ffi::CStr, lua::Function)] = &[$(($lua, $shim)),*];
    };
}

exported! {
    c"Open" => l_open => f_open, c"Close" => l_close => f_close, c"Info" => l_info => f_info,
    c"Switches" => l_switches => f_switches, c"Body" => l_body => f_body, c"FreeBody" => l_free_body => f_free_body,
    c"Spawn" => l_spawn => f_spawn, c"Free" => l_free => f_free, c"Renew" => l_renew => f_renew, c"World" => l_world => f_world,
    c"Boxes" => l_boxes => f_boxes, c"Step" => l_step => f_step, c"Pose" => l_pose => f_pose,
    c"Motion" => l_motion => f_motion, c"State" => l_state => f_state, c"Events" => l_events => f_events,
    c"Broken" => l_broken => f_broken, c"Send" => l_send => f_send, c"Shot" => l_shot => f_shot,
    c"Push" => l_push => f_push, c"Velocity" => l_velocity => f_velocity, c"Explosion" => l_explosion => f_explosion,
    c"Melee" => l_melee => f_melee, c"Flinch" => l_flinch => f_flinch, c"Fire" => l_fire => f_fire,
    c"Tase" => l_tase => f_tase, c"Balance" => l_balance => f_balance, c"CatchFall" => l_catch_fall => f_catch_fall,
    c"HighFall" => l_high_fall => f_high_fall, c"Relax" => l_relax => f_relax, c"Dead" => l_dead => f_dead,
    c"StopTask" => l_stop_task => f_stop_task, c"Strength" => l_strength => f_strength,
    c"Reactions" => l_reactions => f_reactions, c"Override" => l_override => f_override, c"Hold" => l_hold => f_hold,
    c"Follow" => l_follow => f_follow, c"Incoming" => l_incoming => f_incoming, c"Rise" => l_rise => f_rise,
    c"Zero" => l_zero => f_zero, c"RestArms" => l_rest_arms => f_rest_arms, c"ElbowFloor" => l_elbow_floor => f_elbow_floor,
    c"Leash" => l_leash => f_leash, c"Unleash" => l_unleash => f_unleash, c"NearestPart" => l_nearest_part => f_nearest_part,
    c"Water" => l_water => f_water, c"Diagnose" => l_diagnose => f_diagnose, c"Masses" => l_masses => f_masses,
    c"Centres" => l_centres => f_centres, c"Feel" => l_feel => f_feel, c"Drive" => l_drive => f_drive,
    c"Drag" => l_drag => f_drag, c"Undrag" => l_undrag => f_undrag, c"Thrown" => l_thrown => f_thrown,
    c"GetUp" => l_get_up => f_get_up, c"GetUpStop" => l_get_up_stop => f_get_up_stop,
    c"GetUpPace" => l_get_up_pace => f_get_up_pace, c"Pause" => l_pause => f_pause,
    c"Near" => l_near => f_near, c"FallDown" => l_fall_down => f_fall_down, c"Ease" => l_ease => f_ease,
    c"Attacker" => l_attacker => f_attacker, c"GunReady" => l_gun_ready => f_gun_ready,
    c"Dive" => l_dive => f_dive, c"Observe" => l_observe => f_observe, c"Host" => l_host => f_host, c"Hosted" => l_hosted => f_hosted,
    c"LegContacts" => l_leg_contacts => f_leg_contacts, c"AcceptLead" => l_accept_lead => f_accept_lead,
    c"Sync" => l_sync => f_sync, c"Lead" => l_lead => f_lead, c"Seated" => l_seated => f_seated,
}

/// The module's version, for the Lua side's check.
pub const VERSION: &str = env!("CARGO_PKG_VERSION");

/// Garry's Mod calls this when Lua requires the module: it sets the global table `nldelirium`.
///
/// # Safety
/// `l` must be the Lua state the game hands a binary module.
#[unsafe(no_mangle)]
pub unsafe extern "C-unwind" fn gmod13_open(l: State) -> c_int {
    let Some(api) = lua::api() else { return 0 };
    unsafe {
        (api.createtable)(l, 0, FUNCTIONS.len() as c_int + 1);
        for (name, f) in FUNCTIONS {
            (api.pushcclosure)(l, *f, 0);
            (api.setfield)(l, -2, name.as_ptr());
        }
        (api.pushlstring)(l, VERSION.as_ptr() as *const std::ffi::c_char, VERSION.len());
        (api.setfield)(l, -2, c"VERSION".as_ptr());
        (api.setfield)(l, lua::GLOBALS, c"nldelirium".as_ptr());
    }
    0
}

/// Garry's Mod calls this when the Lua state closes: every body and actor goes with it.
///
/// # Safety
/// As `gmod13_open`.
#[unsafe(no_mangle)]
pub unsafe extern "C-unwind" fn gmod13_close(_l: State) -> c_int {
    let _ = std::panic::catch_unwind(|| {
        *ENGINE.lock().unwrap_or_else(|e| e.into_inner()) = None;
    });
    0
}
