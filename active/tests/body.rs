//! The bridge against the real engine, with no game: a made-up carrier skeleton stands, takes a shot and falls, and
//! the pose handed back is the pose taken over.
//!
//! One test function: the engine keeps one random stream and one number table for the whole process, so the checks
//! run in a fixed order instead of on the test harness's threads.

use nldelirium::bridge::{BODIES, BodyOptions, Bone, Engine, Frame, Ground, STEP};
use nldelirium::math::*;

/// A ValveBiped-shaped skeleton of a person 1.6 m tall, facing +X, left at +Y, arms a little out (metres).
/// (name, parent, place, physical body, rig part, fit joint)
const SKELETON: &[(&str, i32, [f32; 3], i32, i32, i32)] = &[
    ("Pelvis", -1, [0.0, 0.0, 0.93], 0, 0, 0),
    ("Spine", 0, [0.0, 0.0, 0.935], -1, 7, -1),
    ("Spine1", 1, [0.0, 0.0, 0.94], 1, 8, -1),
    ("Spine2", 2, [0.0, 0.0, 1.02], -1, 9, -1),
    ("Spine4", 3, [0.0, 0.0, 1.12], 2, 10, 10),
    ("Neck1", 4, [0.0, 0.0, 1.32], -1, 11, 11),
    ("Head1", 5, [0.0, 0.0, 1.40], 3, 12, 12),
    ("L_Clavicle", 4, [0.0, 0.02, 1.29], 4, 13, 13),
    ("L_UpperArm", 7, [0.0, 0.14, 1.28], 5, 14, 14),
    ("L_Forearm", 8, [0.0, 0.22, 1.04], 6, 15, 15),
    ("L_Hand", 9, [0.0, 0.30, 0.82], 7, 16, 16),
    ("L_Finger", 10, [0.0, 0.32, 0.74], -1, -1, -1),
    ("R_Clavicle", 4, [0.0, -0.02, 1.29], 8, 17, 17),
    ("R_UpperArm", 12, [0.0, -0.14, 1.28], 9, 18, 18),
    ("R_Forearm", 13, [0.0, -0.22, 1.04], 10, 19, 19),
    ("R_Hand", 14, [0.0, -0.30, 0.82], 11, 20, 20),
    ("L_Thigh", 0, [0.0, 0.08, 0.90], 12, 1, 1),
    ("L_Calf", 16, [0.0, 0.08, 0.50], 13, 2, 2),
    ("L_Foot", 17, [0.0, 0.08, 0.08], 14, 3, 3),
    ("L_Toe", 18, [0.12, 0.08, 0.02], -1, -1, -1),
    ("R_Thigh", 0, [0.0, -0.08, 0.90], 15, 4, 4),
    ("R_Calf", 20, [0.0, -0.08, 0.50], 16, 5, 5),
    ("R_Foot", 21, [0.0, -0.08, 0.08], 17, 6, 6),
];

fn skeleton(scale: f32) -> Vec<Bone> {
    SKELETON
        .iter()
        .enumerate()
        .map(|(b, &(_, parent, pos, physics, part, joint))| Bone {
            parent,
            pos: [pos[0] * scale, pos[1] * scale, pos[2] * scale],
            // Not all alike: a rig's bones point their own ways, and the pose must come back through them.
            rot: angles_quat(7.0 * b as f32, 23.0 * b as f32, -11.0 * b as f32),
            part,
            joint,
            physics,
        })
        .collect()
}

/// The 18 bodies' frames with the skeleton standing at `at`, turned `yaw` degrees about the upright.
fn standing(bones: &[Bone], at: V3, yaw: f32) -> Vec<Frame> {
    let turn = angles_quat(0.0, yaw, 0.0);
    let mut out = vec![([0.0f32; 3], IDENTITY); BODIES];
    for b in bones.iter().filter(|b| b.physics >= 0) {
        out[b.physics as usize] = (add(at, qrot(turn, b.pos)), qnorm(qmul(turn, b.rot)));
    }
    out
}

fn angle_between(a: Q, b: Q) -> f32 {
    let d = (a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3]).abs().min(1.0);
    2.0 * d.acos().to_degrees()
}

fn run(engine: &mut Engine, seconds: f32) {
    for _ in 0..(seconds / STEP).round() as usize {
        engine.step(STEP);
    }
}

#[test]
fn a_carrier_stands_is_shot_and_falls() {
    let mut engine = Engine::open(None).expect("the engine opens with no game");
    // The engine's own table leaves at 0 the 157 slots that only matter when a game file is parsed (its
    // docs/no-game.md); none is read here.
    assert!((0..=157).contains(&engine.missing), "{} slots of the number table have no value", engine.missing);

    // --- a skeleton the fit refuses says why --------------------------------------------------------
    let mut broken = skeleton(1.0);
    broken[18].joint = -1;
    let why = engine.create_body(broken, BodyOptions::default()).expect_err("a skeleton with no left foot");
    assert!(why.contains("Foot"), "{why}");
    let mut two = skeleton(1.0);
    two[1].physics = 3;
    assert!(engine.create_body(two, BodyOptions::default()).is_err(), "two bones on one body");

    // --- the pose handed back is the pose taken over -------------------------------------------------
    let bones = skeleton(1.0);
    let (body, scale, weight, low) = engine.create_body(bones.clone(), BodyOptions::default()).expect("the body");
    assert!((0.5..2.0).contains(&scale), "scale {scale}");
    assert!((30.0..150.0).contains(&weight), "weight {weight} kg");
    let at = [3.0, -2.0, 0.5];
    let start = standing(&bones, at, 40.0);
    let actor = engine.spawn(body, &start, None, 0.3).expect("the actor");
    let pose = engine.pose(actor).expect("a pose before the first step");
    for i in 0..BODIES {
        let moved = length(sub(pose[i].0, start[i].0));
        let turned = angle_between(pose[i].1, start[i].1);
        // A takeover begins in the pose taken over: what the engine's joints make of it comes in over a third of a
        // second (the bridge's Ease), not as a jump.
        assert!(moved < 1e-3, "body {i} came back {moved} m from where it was taken");
        assert!(turned < 0.1, "body {i} came back turned {turned} degrees");
    }
    // Once that ease is over, the pose is the engine's own: every bone at its own joint, the body fitted to the
    // joints, so the places still agree closely (a body nothing holds up has fallen meanwhile: the hips' own drop
    // is taken out).
    run(&mut engine, 0.35);
    let own = engine.pose(actor).expect("the engine's own pose");
    let fell = sub(own[0].0, start[0].0);
    for i in 0..BODIES {
        let moved = length(sub(sub(own[i].0, fell), start[i].0));
        assert!(moved < 0.2, "body {i} is {moved} m from where it was taken, the fall apart, once the engine has it");
    }
    assert!(engine.destroy(actor));
    assert!(!engine.destroy(actor), "an actor is destroyed once");

    // --- nothing pulls at a body in the pose it was fitted in ------------------------------------------
    // Fitted to a carrier's bones as they are, the engine's hips sat pitched in their limits and its first steps
    // pulled them out: 4 cm and 20 degrees on the first carriers measured, at every takeover (Engine::seat).
    let actor = engine.spawn(body, &start, None, 0.3).expect("the actor");
    for _ in 0..3 {
        engine.step(STEP);
    }
    // (a pose is between the last two steps: a hair short of a step shows the latest)
    engine.step(STEP * 0.999);
    let pose = engine.pose(actor).unwrap();
    // The hips, the spine's two bodies and the thighs (a limp neck and limp arms begin to give at once).
    for i in [0, 1, 2, 12, 15] {
        let turned = angle_between(pose[i].1, start[i].1);
        assert!(turned < 1.5, "body {i} turned {turned} degrees in a limp body's first steps");
    }
    let slid = sub(pose[0].0, start[0].0);
    assert!(slid[0].hypot(slid[1]) < 0.005, "the hips slid {} m in a limp body's first steps", slid[0].hypot(slid[1]));
    assert!(engine.destroy(actor));

    // --- where its soles are, and ankles fitted lower for a model in shoes ---------------------------------
    assert!(low.abs() < 0.12, "the fitted body's soles are {low} m from the skeleton's ground");
    let (heeled, _, _, lower) = engine.create_body(bones.clone(), BodyOptions { drop: 0.05, ..BodyOptions::default() }).expect("a body in heels");
    assert!((0.03..0.09).contains(&(low - lower)), "ankles fitted 5 cm lower put the soles {} m lower", low - lower);
    assert!(engine.destroy_body(heeled));

    // --- it stands ---------------------------------------------------------------------------------
    let start = standing(&bones, [0.0; 3], 0.0);
    let actor = engine.spawn(body, &start, None, 0.3).expect("the actor");
    assert!(engine.set_world(actor, Some([0.0, 0.0, 0.0, 40.0]), None).expect("a floor") > 0, "a floor is triangles too");
    engine.balance(actor, None).expect("balancing");
    run(&mut engine, 4.0);
    let state = engine.state(actor, 1.0).expect("the state");
    let pose = engine.pose(actor).unwrap();
    assert!(engine.broken(actor).is_none(), "{:?}", engine.broken(actor));
    assert!(pose[0].0[2] > 0.75, "the hips are at {} m after 4 s: it should still stand", pose[0].0[2]);
    assert!(pose[3].0[2] > 1.2, "the head is at {} m", pose[3].0[2]);
    assert_eq!(state[1], 0.0, "not fallen");
    assert_eq!(state[32], 240.0, "one step a sixtieth of a second at its own size");

    // --- between two steps the pose is between them ---------------------------------------------------
    engine.step(STEP * 0.5);
    let half = engine.pose(actor).unwrap();
    engine.step(STEP * 0.5);
    let full = engine.pose(actor).unwrap();
    let steps = engine.state(actor, 1.0).unwrap()[32];
    assert_eq!(steps, 241.0, "two half ticks are one step");
    assert!(length(sub(half[3].0, full[3].0)) < 0.02);

    // --- a killing shot floors it --------------------------------------------------------------------
    let chest = pose[2].0;
    let part = engine.shot(actor, add(chest, [-5.0, 0.0, 0.0]), [1.0, 0.0, 0.0], 0.0, 60.0, "*", 0.0).expect("the shot");
    assert!((0..21).contains(&part), "part {part}");
    run(&mut engine, 5.0);
    let state = engine.state(actor, 1.0).unwrap();
    let pose = engine.pose(actor).unwrap();
    assert_eq!(state[7], 1.0, "dead");
    assert!(pose[3].0[2] < 0.6, "the head is at {} m five seconds after a killing shot", pose[3].0[2]);
    assert!(pose[3].0[2] > -0.2, "and not through the floor ({})", pose[3].0[2]);
    assert!(engine.broken(actor).is_none());

    // --- ground as a patch of heights: a body dropped on a slab above the floor lands on the slab ------
    let heights = vec![1.0f32; 21 * 21];
    let ground = Ground { x0: -2.0, y0: -2.0, cell: 0.2, nx: 21, ny: 21, heights: &heights };
    let lifted = standing(&bones, [0.0, 0.0, 1.0], 0.0);
    let other = engine.spawn(body, &lifted, None, 0.7).expect("a second actor");
    assert_eq!(engine.set_world(other, None, Some(ground)).expect("a patch of ground"), 800);
    engine.balance(other, None).unwrap();
    run(&mut engine, 2.0);
    let pose = engine.pose(other).unwrap();
    assert!(pose[0].0[2] > 1.7, "the hips are at {} m: it stands on the slab at 1 m", pose[0].0[2]);

    // --- a moving box knocks a standing body ---------------------------------------------------------
    let before = pose[0].0;
    for k in 0..30 {
        // A crate 0.6 m a side coming from behind at 6 m/s: the host moves it, a step at a time.
        let x = before[0] - 1.0 + 6.0 * STEP * k as f32;
        let boxes = [x, before[1], before[2], 0.0, 0.0, 0.0, 1.0, 0.3, 0.3, 0.3, 6.0, 0.0, 0.0];
        engine.set_boxes(other, &boxes, &[1], &[0.0; 3]).expect("a box");
        engine.step(STEP);
    }
    engine.set_boxes(other, &[], &[], &[]).expect("no box");
    run(&mut engine, 0.5);
    let pose = engine.pose(other).unwrap();
    assert!(pose[0].0[0] > before[0] + 0.15, "the hips moved from {} to {} with a box driven into them", before[0], pose[0].0[0]);

    // --- messages, and what is refused ---------------------------------------------------------------
    assert!(engine.send(other, "bodyRelax start=true").is_ok());
    assert!(engine.send(other, "noSuchBehaviour start=true").is_err());
    assert!(engine.send(9999, "bodyRelax start=true").is_err());
    assert!(engine.spawn(body, &start[..5], None, 0.1).is_err(), "five frames are not a body");
    assert!(!engine.destroy_body(body), "a body with actors stays");
    assert!(engine.destroy(actor) && engine.destroy(other));
    assert!(engine.destroy_body(body));
    assert_eq!((engine.actor_count(), engine.body_count()), (0, 0));

    // --- a small character runs at a person's size, on its own clock ------------------------------------
    let small = skeleton(0.6);
    let (body, scale, _, _) = engine.create_body(small.clone(), BodyOptions::default()).expect("a small body");
    assert!(scale < 0.75, "a 0.96 m character runs scaled ({scale})");
    let actor = engine.spawn(body, &standing(&small, [0.0; 3], 0.0), None, 0.3).unwrap();
    engine.set_world(actor, Some([0.0, 0.0, 0.0, 40.0]), None).unwrap();
    engine.balance(actor, None).unwrap();
    run(&mut engine, 3.0);
    let pose = engine.pose(actor).unwrap();
    let steps = engine.state(actor, 1.0).unwrap()[32];
    assert!(pose[0].0[2] > 0.42, "the small one's hips are at {} m after 3 s", pose[0].0[2]);
    assert!(steps > 190.0, "a small body's clock runs faster than a person's ({steps} steps in 3 s)");
    assert!(engine.destroy(actor) && engine.destroy_body(body));

    // --- a hit in the tick of a takeover pushes as the same hit a second later --------------------------
    // Far from the world's origin, where an agent's first steps once read the way there as the body's own speed
    // (a character thrown at 47 m/s by this very shot), and where a push right after a placing once arrived at a
    // quarter of its strength.
    let bones = skeleton(1.0);
    let (body, _, weight, low) = engine.create_body(bones.clone(), BodyOptions::default()).expect("the body");
    let floor = [25.0f32, -30.0, 4.0];
    let (push, dir) = (20.0f32, [0.0f32, 1.0, 0.0]);
    for wait in [0.0f32, 1.0] {
        let actor = engine.spawn(body, &standing(&bones, [floor[0], floor[1], floor[2] - low], 70.0), None, 0.3).expect("the actor");
        engine.set_world(actor, Some([floor[0], floor[1], floor[2], 40.0]), None).unwrap();
        engine.balance(actor, None).unwrap();
        run(&mut engine, wait);
        let hips = engine.pose(actor).unwrap()[0].0;
        let was = engine.state(actor, 1.0).unwrap()[18];
        engine.shot(actor, sub(add(hips, [0.0, 0.0, 0.15]), dir), dir, 181.0, push, "*", 0.0).expect("the shot");
        let mut top = 0.0f32;
        let mut gained = 0.0f32;
        for k in 0..60 {
            engine.step(STEP);
            let st = engine.state(actor, 1.0).unwrap();
            if k == 0 {
                gained = st[18] - was;
            }
            top = top.max((st[17] * st[17] + st[18] * st[18] + st[19] * st[19]).sqrt());
        }
        let moved = length(sub(engine.pose(actor).unwrap()[0].0, hips));
        // The whole push would move the body at push / weight; its feet on the ground take some of it.
        let whole = push / weight;
        assert!(gained > 0.3 * whole && gained < 1.6 * whole, "{wait} s after the takeover a {push} N s push moved the body at {gained} m/s (the whole of it: {whole})");
        assert!(top < 2.5, "{wait} s after the takeover the body went {top} m/s");
        assert!(moved < 1.5, "{wait} s after the takeover the shot carried the hips {moved} m in a second");
        assert!(engine.broken(actor).is_none());
        assert!(engine.destroy(actor));
    }
    assert!(engine.destroy_body(body));

    bodies_step_side_by_side(&mut engine);
    colliders_follow_and_feel(&mut engine);
    it_gets_up(&mut engine);
    standing_feet_do_not_creep(&mut engine);
    a_box_is_a_wall(&mut engine);
    the_ease_lasts_as_the_poses_differ(&mut engine);
    it_points_its_gun_dives_and_goes_over_an_edge(&mut engine);
    the_arms_rest_bent_by_the_sides(&mut engine);
    the_elbows_stay_bent_and_the_head_looks_up(&mut engine);
}

/// What a reaction does with an arm it has nothing for and with the head, with the bridge's rest (an elbow floor and
/// the neck recentred at the bind pose, `Engine::rest`) and without it (`arms_at_rest` off): over 5 s after a shot,
/// the least and the mean bend of the arm on the side of a thigh that is shot, and after a shot in the chest with
/// the shooter's head given, how many of 20 looks had the face within 35 degrees of the shooter and how many had it
/// more than 30 degrees down. The skeleton faces +X.
fn reaction_arm_and_head(engine: &mut Engine, body: u32, bones: &[Bone], low: f32, at: [f32; 2], rest: bool) -> (f32, f32, usize, usize, f32) {
    let floor = [at[0], at[1], 1.0f32];
    let head0 = standing(bones, [0.0; 3], 0.0)[3].1;
    let stand = |engine: &mut Engine| {
        engine.arms_at_rest = rest;
        let actor = engine.spawn(body, &standing(bones, [floor[0], floor[1], floor[2] - low], 0.0), None, 0.3).expect("an actor");
        engine.arms_at_rest = true;
        engine.set_world(actor, Some([floor[0], floor[1], floor[2], 30.0]), None).unwrap();
        engine.balance(actor, None).unwrap();
        run(engine, 2.0);
        actor
    };
    let face = |p: &[Frame; BODIES]| qrot(qmul(p[3].1, qconj(head0)), [1.0, 0.0, 0.0]);
    // The arm on the left, when the left thigh is shot from the front: the right hand goes to the wound.
    let actor = stand(engine);
    let level = face(&engine.pose(actor).unwrap())[2].asin().to_degrees();
    let thigh = engine.pose(actor).unwrap()[12].0;
    engine.shot(actor, add(thigh, [0.4, 0.0, 0.0]), [-1.0, 0.0, 0.0], 154.0, 4.0, "*", 0.0).expect("the shot");
    let (mut least, mut sum) = (180.0f32, 0.0f32);
    for _ in 0..20 {
        run(engine, 0.25);
        let bend = arm_angles(engine, actor)[0][2];
        (least, sum) = (least.min(bend), sum + bend / 20.0);
    }
    assert!(engine.destroy(actor));
    // The head, shot in the chest by someone standing 5 m ahead.
    let actor = stand(engine);
    let shooter = [floor[0] + 5.0, floor[1], floor[2] + 1.5];
    let place = |up: f32| [shooter[0], shooter[1], shooter[2] - up];
    engine.set_attacker(actor, Some([place(0.7), place(0.45), place(0.25), shooter]), false).unwrap();
    let chest = engine.pose(actor).unwrap()[2].0;
    engine.shot(actor, add(chest, [0.4, 0.0, 0.0]), [-1.0, 0.0, 0.0], 154.0, 4.0, "*", 0.0).expect("the shot");
    let (mut at_shooter, mut down) = (0, 0);
    for _ in 0..20 {
        run(engine, 0.25);
        let p = engine.pose(actor).unwrap();
        let f = face(&p);
        let to = sub(shooter, p[3].0);
        let to = scale(to, 1.0 / length(to));
        if dot(f, to).clamp(-1.0, 1.0).acos().to_degrees() < 35.0 { at_shooter += 1; }
        if f[2].asin().to_degrees() < -30.0 { down += 1; }
    }
    assert!(engine.broken(actor).is_none());
    assert!(engine.destroy(actor));
    (least, sum, at_shooter, down, level)
}

/// The engine's reactions aim an arm they have nothing for straight, and its head looks and several reactions take a
/// neck at 0 for a level head where a carrier's bind pose holds the neck bent forward: an arm hung straight for
/// seconds, and the head stayed down, at the shooter too (the user's report of 2026-12-03 on the fifth round). With
/// the rest the arm stays bent and the head comes up to the shooter. (Called at the end of the one ordered test.)
fn the_elbows_stay_bent_and_the_head_looks_up(engine: &mut Engine) {
    let bones = skeleton(1.0);
    let (body, _, _, low) = engine.create_body(bones.clone(), BodyOptions::default()).expect("the body");
    let (least, mean, at_shooter, down, level) = reaction_arm_and_head(engine, body, &bones, low, [40.0, -30.0], true);
    let (least0, mean0, at_shooter0, down0, level0) = reaction_arm_and_head(engine, body, &bones, low, [40.0, -30.0], false);
    println!("with the rest: the left elbow at least {least:.1} degrees, {mean:.1} on average; the face at the shooter {at_shooter} of 20, down {down}; level {level:.1}");
    println!("without: the left elbow at least {least0:.1} degrees, {mean0:.1} on average; the face at the shooter {at_shooter0} of 20, down {down0}; level {level0:.1}");
    assert!(mean >= 9.0 && mean > mean0 + 4.0, "the arm left out of a thigh's wound grab: {mean} degrees on average (without the floor: {mean0})");
    assert!(least >= 3.0, "the arm left out of a thigh's wound grab straightened to {least} degrees");
    assert!(level.abs() < 10.0, "standing, the face is {level} degrees from level");
    assert!(at_shooter >= 8 && at_shooter > at_shooter0, "shot in the chest, the face was at the shooter {at_shooter} of 20 times (without: {at_shooter0})");
    assert!(down <= 8 && down < down0, "shot in the chest, the face was down {down} of 20 times (without: {down0})");
    assert!(engine.destroy_body(body));
}

/// Each arm of a body standing on the engine's balance: how far the upper arm is out from the side and ahead of
/// hanging, and how far the elbow is bent (degrees). The skeleton faces +X with its left at +Y.
fn arm_angles(engine: &Engine, actor: u32) -> [[f32; 3]; 2] {
    let p = engine.pose(actor).unwrap();
    let mut out = [[0.0f32; 3]; 2];
    for (k, (ua, fa, hand, side)) in [(5usize, 6usize, 7usize, 1.0f32), (9, 10, 11, -1.0)].into_iter().enumerate() {
        let u = sub(p[fa].0, p[ua].0);
        let f = sub(p[hand].0, p[fa].0);
        let cos = (dot(u, f) / (length(u) * length(f))).clamp(-1.0, 1.0);
        out[k] = [(u[1] * side).atan2(-u[2]).to_degrees(), u[0].atan2(-u[2]).to_degrees(), cos.acos().to_degrees()];
    }
    out
}

/// The engine brings every joint its behaviours have nothing else for back to its zero pose, which it takes from the
/// pose its agent is made in: the fit's, the carrier's bind pose. A carrier's arms are out from its sides there (this
/// skeleton's 18 degrees, a citizen's 41) and straight, and the engine held them so whatever the body did (the
/// user's report of 2026-12-03). Every agent is given arms at rest instead (Engine::rest_arms): standing, they hang
/// by the sides with the elbows bent, a fresh agent's too; pushed, they swing.
/// (Called at the end of the one ordered test.)
fn the_arms_rest_bent_by_the_sides(engine: &mut Engine) {
    let bones = skeleton(1.0);
    let (body, _, _, low) = engine.create_body(bones.clone(), BodyOptions::default()).expect("the body");
    let floor = [-20.0f32, 30.0, 1.0];
    let actor = engine.spawn(body, &standing(&bones, [floor[0], floor[1], floor[2] - low], 0.0), None, 0.3).expect("an actor");
    engine.set_world(actor, Some([floor[0], floor[1], floor[2], 30.0]), None).unwrap();
    engine.balance(actor, None).unwrap();
    assert!(engine.events(actor).iter().all(|e| !e.contains("the arms at rest")), "the arms were put at rest");
    run(engine, 3.0);
    let mut bent = 0.0f32;
    for (side, [out, ahead, bend]) in arm_angles(engine, actor).into_iter().enumerate() {
        println!("standing, arm {side}: {out:.1} deg out, {ahead:.1} ahead, the elbow bent {bend:.1}");
        bent = bent.max(bend);
        assert!((-2.0..15.0).contains(&out), "arm {side} is {out} degrees out from the side");
        assert!((-10.0..20.0).contains(&ahead), "arm {side} is {ahead} degrees ahead of hanging");
        assert!((6.0..40.0).contains(&bend), "arm {side}'s elbow is bent {bend} degrees");
    }
    // Pushed from behind, the arms swing: the elbows bend further.
    let chest = engine.pose(actor).unwrap()[2].0;
    engine.push(actor, chest, [30.0, 0.0, 0.0]).unwrap();
    let mut most = 0.0f32;
    for _ in 0..40 {
        run(engine, 0.05);
        most = arm_angles(engine, actor).iter().fold(most, |m, a| m.max(a[2]));
    }
    println!("pushed, the elbows bent as far as {most:.1} degrees");
    assert!(most > bent + 4.0, "pushed, the elbows bent only {most} degrees (standing: {bent})");
    // A fresh agent (the one a body that fell is given) rests its arms too.
    run(engine, 2.0);
    engine.renew(actor, 0.4, None).expect("a fresh agent");
    engine.balance(actor, None).unwrap();
    run(engine, 3.0);
    for (side, [out, _, bend]) in arm_angles(engine, actor).into_iter().enumerate() {
        assert!((-2.0..15.0).contains(&out) && (6.0..40.0).contains(&bend), "a fresh agent's arm {side}: {out} degrees out, the elbow bent {bend}");
    }
    let zero = engine.zero_angles(actor, &[]).expect("the zero pose");
    assert!(zero.iter().all(|z| z.iter().all(|x| x.is_finite())));
    assert!(engine.destroy(actor));
    assert!(engine.destroy_body(body));
}

/// How far the middle of the two ankles is from `from`, along the ground, metres.
fn feet_moved(engine: &Engine, actor: u32, from: V3) -> f32 {
    let pose = engine.pose(actor).unwrap();
    let mid = scale(add(pose[14].0, pose[17].0), 0.5);
    (mid[0] - from[0]).hypot(mid[1] - from[1])
}

/// A body the engine keeps on its feet slides away under itself, a centimetre a second at first (the third round's
/// measurements: every body tried, every floor, every friction). The bridge takes that creep back out of every step,
/// and leaves a body that is pushed to step as it will.
/// (Called at the end of the one ordered test.)
fn standing_feet_do_not_creep(engine: &mut Engine) {
    let bones = skeleton(1.0);
    let (body, _, _, low) = engine.create_body(bones.clone(), BodyOptions::default()).expect("the body");
    let floor = [40.0f32, 12.0, 3.0];
    let mut slid = [0.0f32; 2];
    for (k, planted) in [false, true].into_iter().enumerate() {
        Engine::set_plant(planted);
        let actor = engine.spawn(body, &standing(&bones, [floor[0], floor[1], floor[2] - low], 0.0), None, 0.3).expect("an actor");
        engine.set_world(actor, Some([floor[0], floor[1], floor[2], 30.0]), None).unwrap();
        engine.balance(actor, None).unwrap();
        // The first second is the engine finding its stance: the creep is what comes after.
        run(engine, 1.0);
        let pose = engine.pose(actor).unwrap();
        let from = scale(add(pose[14].0, pose[17].0), 0.5);
        run(engine, 7.0);
        slid[k] = feet_moved(engine, actor, from);
        let st = engine.state(actor, 2.0).unwrap();
        assert!(st[0] != 0.0 && st[1] == 0.0, "the body stands (planted: {planted})");
        if planted {
            // Pushed hard, it still steps away and keeps its feet under it.
            let chest = engine.pose(actor).unwrap()[2].0;
            engine.push(actor, chest, [-60.0, 0.0, 0.0]).unwrap();
            run(engine, 3.0);
            let stepped = feet_moved(engine, actor, from);
            let st = engine.state(actor, 2.0).unwrap();
            assert!(stepped > 0.2, "a 60 N s push moved its planted feet {stepped} m");
            assert!(st[0] != 0.0 && st[1] == 0.0, "it kept its balance by stepping");
        }
        assert!(engine.destroy(actor));
    }
    println!("standing seven seconds, the feet went {:.1} cm as the engine has them and {:.1} cm planted", slid[0] * 100.0, slid[1] * 100.0);
    assert!(slid[0] > 0.012, "the engine's creep is gone ({} m): the correction may go too", slid[0]);
    assert!(slid[1] < 0.004, "planted feet went {} m in seven seconds", slid[1]);
    Engine::set_plant(true);
    assert!(engine.destroy_body(body));
}

/// A box of an actor's world is a wall to its body: a pushed body stops at it, a thin one as a thick one, and the
/// box is still there in a world made again (the game gives the ground again every couple of seconds). And a shot
/// that passes close by is felt, one that passes far off is not.
/// (Called at the end of the one ordered test.)
fn a_box_is_a_wall(engine: &mut Engine) {
    let bones = skeleton(1.0);
    let (body, _, _, low) = engine.create_body(bones.clone(), BodyOptions::default()).expect("the body");
    let floor = [-30.0f32, 9.0, 1.0];
    // (the wall's thickness or 0 for none, the world made again after the boxes) -> how far back the hips went
    let mut went = vec![];
    for (thick, again) in [(0.0f32, false), (0.2, false), (0.05, false), (0.2, true)] {
        let actor = engine.spawn(body, &standing(&bones, [floor[0], floor[1], floor[2] - low], 0.0), None, 0.3).expect("an actor");
        engine.set_world(actor, Some([floor[0], floor[1], floor[2], 30.0]), None).unwrap();
        if thick > 0.0 {
            // Half a metre behind it (it faces +x), two metres wide and high.
            let b = [floor[0] - 0.5 - thick * 0.5, floor[1], floor[2] + 1.0, 0.0, 0.0, 0.0, 1.0, thick * 0.5, 1.0, 1.0, 0.0, 0.0, 0.0];
            engine.set_boxes(actor, &b, &[1], &[0.0, 0.0, 0.0]).expect("the box");
        }
        if again {
            engine.set_world(actor, Some([floor[0], floor[1], floor[2], 30.0]), None).unwrap();
        }
        engine.balance(actor, None).unwrap();
        run(engine, 1.0);
        let chest = engine.pose(actor).unwrap()[2].0;
        engine.push(actor, chest, [-90.0, 0.0, 0.0]).unwrap();
        let mut most = 0.0f32;
        for _ in 0..240 {
            engine.step(STEP);
            for f in engine.pose(actor).unwrap().iter() {
                most = most.max(floor[0] - f.0[0]);
            }
        }
        assert!(engine.broken(actor).is_none());
        went.push(most);
        assert!(engine.destroy(actor));
    }
    println!("pushed back with 90 N s, the furthest body went {:.2} m with no wall, {:.2} m with one of 20 cm, {:.2} m with one of 5 cm, {:.2} m in a world made again", went[0], went[1], went[2], went[3]);
    assert!(went[0] > 0.9, "with no wall the push carried it only {} m", went[0]);
    for (k, w) in went.iter().enumerate().skip(1) {
        // A body's frame is a bone's: its shape reaches a few centimetres further, never the bone past the wall's face.
        assert!(*w < 0.62, "wall {k}: a body went {w} m back, the wall's face is at 0.5 m");
    }

    let actor = engine.spawn(body, &standing(&bones, [floor[0], floor[1], floor[2] - low], 0.0), None, 0.3).expect("an actor");
    engine.set_world(actor, Some([floor[0], floor[1], floor[2], 30.0]), None).unwrap();
    engine.balance(actor, None).unwrap();
    run(engine, 1.0);
    let head = engine.pose(actor).unwrap()[3].0;
    assert_eq!(engine.near_miss(actor, add(head, [0.3, 6.0, 0.0]), [0.0, -1.0, 0.0]), Ok(true), "a shot 30 cm past the head");
    assert_eq!(engine.near_miss(actor, add(head, [3.0, 6.0, 0.0]), [0.0, -1.0, 0.0]), Ok(false), "a shot 3 m past the head");
    assert!(engine.near_miss(actor, head, [0.0, 0.0, 0.0]).is_err(), "a shot with no direction");
    run(engine, 2.0);
    let st = engine.state(actor, 2.0).unwrap();
    assert!(st[0] != 0.0 && st[1] == 0.0 && engine.broken(actor).is_none(), "it stands after the near miss");
    // The staged fall needs somewhere to fall to; on a plain floor the engine starts none, and says so.
    assert_eq!(engine.fall_down(actor, -1.0), Ok(false));
    assert!(engine.fall_down(actor, f32::NAN).is_err());
    assert!(engine.destroy(actor));
    assert!(engine.destroy_body(body));
}

/// A takeover's ease lasts as long as the pose taken is far from the pose the engine can hold: taken in the pose
/// its body was fitted in, a moment; taken with an arm turned a right angle about its own length (which the engine's
/// elbow cannot follow), longer; never past six tenths of a second.
/// (Called at the end of the one ordered test.)
fn the_ease_lasts_as_the_poses_differ(engine: &mut Engine) {
    let bones = skeleton(1.0);
    let (body, _, _, low) = engine.create_body(bones.clone(), BodyOptions::default()).expect("the body");
    let at = [70.0f32, -20.0, 2.0 - low];
    let plain = standing(&bones, at, 0.0);
    let actor = engine.spawn(body, &plain, None, 0.3).expect("an actor");
    let (short, left) = engine.ease(actor);
    assert!(short >= 0.15 && short <= 0.6 && left == short, "the ease of the fitted pose: {short} s, {left} s left");
    assert!(engine.destroy(actor));
    // The left forearm and hand turned 90 degrees about the forearm's own length.
    let mut twisted = plain.clone();
    let along = scale(sub(plain[7].0, plain[6].0), 1.0 / length(sub(plain[7].0, plain[6].0)));
    let h = std::f32::consts::FRAC_PI_4;
    let turn = [along[0] * h.sin(), along[1] * h.sin(), along[2] * h.sin(), h.cos()];
    for i in [6, 7] {
        twisted[i].1 = qnorm(qmul(turn, plain[i].1));
    }
    let actor = engine.spawn(body, &twisted, None, 0.3).expect("an actor");
    let (long, _) = engine.ease(actor);
    println!("a takeover's ease: {short:.2} s in the fitted pose, {long:.2} s with a forearm turned a right angle");
    assert!(long > short + 0.1 && long <= 0.6, "the ease of a twisted pose: {long} s after {short} s");
    // It runs out, and the pose handed out is the engine's own from then on.
    engine.set_world(actor, Some([at[0], at[1], 2.0, 30.0]), None).unwrap();
    engine.balance(actor, None).unwrap();
    run(engine, long + STEP * 2.0);
    assert_eq!(engine.ease(actor), (0.0, 0.0));
    assert!(engine.destroy(actor));
    assert!(engine.destroy_body(body));
}

/// A character the engine moves knows who it is up against: it points the gun in its hand there, and the engine
/// says when the gun would fire; with no one, no shot is timed. Shot at twice, a moment apart, one that dives goes
/// down out of the line and one that does not keeps its feet. And the staged fall begins only at an edge, the way
/// its heading looks (0 ahead, a half behind).
/// (Called at the end of the one ordered test.)
fn it_points_its_gun_dives_and_goes_over_an_edge(engine: &mut Engine) {
    let bones = skeleton(1.0);
    let (body, _, _, low) = engine.create_body(bones.clone(), BodyOptions::default()).expect("the body");
    let floor = [-70.0f32, 40.0, 2.0];
    let at = [floor[0], floor[1], floor[2] - low];
    // The attacker: three metres ahead of it (+x) and two to its left (+y).
    let feet = [floor[0] + 3.0, floor[1] + 2.0, floor[2]];
    let them = [add(feet, [0.0, 0.0, 0.95]), add(feet, [0.0, 0.0, 1.1]), add(feet, [0.0, 0.0, 1.3]), add(feet, [0.0, 0.0, 1.6])];
    let actor = engine.spawn(body, &standing(&bones, at, 0.0), None, 0.3).expect("an actor");
    engine.set_world(actor, Some([floor[0], floor[1], floor[2], 60.0]), None).unwrap();
    engine.balance(actor, None).unwrap();
    run(engine, 1.0);
    assert!(!engine.gun_ready(actor).unwrap(), "a gun is ready before there is anyone to point it at");
    engine.set_attacker(actor, Some(them), true).unwrap();
    let (mut shots, mut nearest) = (0, 180.0f32);
    for step in 0..(4.0 / STEP).round() as usize {
        engine.step(STEP);
        if engine.gun_ready(actor).unwrap() {
            shots += 1;
        }
        if step as f32 * STEP > 0.5 {
            let pose = engine.pose(actor).unwrap();
            let (arm, to) = (sub(pose[11].0, pose[10].0), sub(them[2], pose[10].0));
            nearest = nearest.min((dot(arm, to) / (length(arm) * length(to))).clamp(-1.0, 1.0).acos().to_degrees());
        }
    }
    println!("an attacker and a gun: the right forearm came within {nearest:.1} degrees of the attacker's chest, and the gun was ready {shots} times in four seconds");
    assert!(nearest < 20.0, "the gun was never pointed: {nearest} degrees off at best");
    assert!((3..=40).contains(&shots), "the gun was ready {shots} times in four seconds");
    let st = engine.state(actor, 2.0).unwrap();
    assert!(st[0] != 0.0 && st[1] == 0.0 && engine.broken(actor).is_none(), "it stands while it points");
    // No one any more: no shot is timed.
    engine.set_attacker(actor, None, false).unwrap();
    run(engine, 1.0);
    let mut after = 0;
    for _ in 0..(2.0 / STEP).round() as usize {
        engine.step(STEP);
        if engine.gun_ready(actor).unwrap() {
            after += 1;
        }
    }
    assert_eq!(after, 0, "the gun is ready with no one to point it at");
    assert!(engine.set_attacker(actor, Some([[f32::NAN, 0.0, 0.0], them[1], them[2], them[3]]), true).is_err());
    assert!(engine.set_dive(actor, f32::NAN).is_err() && engine.set_dive(actor, -1.0).is_err());
    assert!(engine.destroy(actor));

    // Shot at twice, seven tenths of a second apart, from three metres ahead and half a metre past its chest.
    let mut hips = [0.0f32; 2];
    for (k, gap) in [0.0f32, 1.2].into_iter().enumerate() {
        let actor = engine.spawn(body, &standing(&bones, at, 0.0), None, 0.3).expect("an actor");
        engine.set_world(actor, Some([floor[0], floor[1], floor[2], 60.0]), None).unwrap();
        engine.balance(actor, None).unwrap();
        run(engine, 1.0);
        engine.set_dive(actor, gap).unwrap();
        let chest = engine.pose(actor).unwrap()[2].0;
        let from = [chest[0] + 3.0, chest[1] + 0.5, chest[2]];
        assert!(engine.near_miss(actor, from, [-1.0, 0.0, 0.0]).unwrap(), "a shot half a metre off is not felt");
        run(engine, 0.7);
        engine.near_miss(actor, from, [-1.0, 0.0, 0.0]).unwrap();
        run(engine, 2.0);
        hips[k] = engine.pose(actor).unwrap()[0].0[2] - floor[2];
        assert!(engine.broken(actor).is_none());
        assert!(engine.destroy(actor));
    }
    println!("shot at twice: two seconds on, the hips of one that does not dive are {:.2} m up, of one that dives {:.2} m", hips[0], hips[1]);
    assert!(hips[0] > 0.7, "one that does not dive went down ({} m)", hips[0]);
    assert!(hips[1] < hips[0] - 0.25, "one that dives stayed up ({} m against {} m)", hips[1], hips[0]);

    // A plateau that ends seven tenths of a metre ahead of it.
    let (nx, ny, cell) = (41usize, 41usize, 0.25f32);
    let (x0, y0) = (floor[0] - 5.0, floor[1] - 5.0);
    let mut heights = vec![floor[2]; nx * ny];
    for iy in 0..ny {
        for ix in 0..nx {
            if x0 + ix as f32 * cell - floor[0] > 0.7 {
                heights[iy * nx + ix] = floor[2] - 2.5;
            }
        }
    }
    // The heading is the world's, not the body's: a quarter is +x whichever way the body faces (0 is -y, a half +y,
    // three quarters -x; the bridge's first trial, on a body that faced -y, could not tell the two apart).
    for yaw in [0.0f32, 90.0, 180.0] {
        let mut found = String::new();
        let mut began = [false; 8];
        for (k, b) in began.iter_mut().enumerate() {
            let actor = engine.spawn(body, &standing(&bones, at, yaw), None, 0.3).expect("an actor");
            engine.set_world(actor, None, Some(Ground { x0, y0, cell, nx, ny, heights: &heights })).unwrap();
            engine.balance(actor, None).unwrap();
            run(engine, 1.0);
            *b = engine.fall_down(actor, k as f32 / 8.0).unwrap();
            run(engine, 0.5);
            assert!(engine.broken(actor).is_none());
            assert!(engine.destroy(actor));
            found += if *b { "Y" } else { "-" };
        }
        println!("a drop at +x, the body turned {yaw:3.0} degrees: the staged fall begins for the headings {found} (eighths of a turn)");
        assert!(began[2], "the staged fall did not begin toward the edge (turned {yaw})");
        assert!(!began[0] && !began[4] && !began[6], "the staged fall began away from the edge (turned {yaw}): {found}");
    }
    assert!(engine.destroy_body(body));
}

/// A body that lies gets up by the engine's playroom's clip for how it lies, without a jump at its start, without
/// going under the floor, and ends standing where a fresh agent keeps its balance.
/// (Called at the end of the one ordered test.)
fn it_gets_up(engine: &mut Engine) {
    let bones = skeleton(1.0);
    let (body, _, _, low) = engine.create_body(bones.clone(), BodyOptions::default()).expect("the body");
    let floor = [4.0f32, 9.0, 1.5];
    let hips_standing = bones[0].pos[2] - low;
    let mut clips = vec![];
    // Laid on its front and on its back, limp, and left to settle. (Until the sixth round each was pushed over, from
    // behind and from the front: which side a pushed body lands on is a chaotic edge, and the push that gave each side
    // changed with every change to how the body stands, 130 N s, 180, 260.)
    for (pitch, how) in [(90.0f32, "laid on its front"), (-90.0, "laid on its back")] {
        let turn = angles_quat(pitch, 0.0, 0.0);
        let hips = [floor[0], floor[1], floor[2] + 0.16];
        let laid: Vec<Frame> = standing(&bones, [0.0; 3], 0.0).iter().map(|f| {
            let from_hips = sub(f.0, bones[0].pos);
            (add(hips, qrot(turn, from_hips)), qnorm(qmul(turn, f.1)))
        }).collect();
        let actor = engine.spawn(body, &laid, None, 0.3).expect("the actor");
        engine.set_world(actor, Some([floor[0], floor[1], floor[2], 40.0]), None).unwrap();
        engine.relax(actor, -1.0, -1.0).unwrap();
        run(engine, 4.0);
        let lying = engine.pose(actor).unwrap();
        assert!(lying[0].0[2] - floor[2] < 0.5 * hips_standing, "{how}: it lies (its hips {} m over the floor)", lying[0].0[2] - floor[2]);
        // As the game has it: the body was the game's own ragdoll while it lay, a fresh agent takes it as it lies (and
        // its first steps pull the pose into the engine's joints), and the get-up is given the pose it lay in.
        engine.renew(actor, 0.5, Some(&lying.to_vec())).expect("a fresh agent as it lies");
        assert_eq!(engine.state(actor, 1.0).unwrap()[34], 0.0, "no get-up yet");
        assert!(engine.get_up(actor, Some(&lying[..5])).is_err(), "five frames are not a body");
        let (seconds, clip) = engine.get_up(actor, Some(&lying.to_vec())).expect("the get-up");
        assert!((1.5..6.0).contains(&seconds) && clip < 2, "{how}: a get-up of {seconds} s, clip {clip}");
        assert_eq!(engine.state(actor, 1.0).unwrap()[34], 1.0, "under way");
        clips.push(clip);
        // The first steps: no body leaves where it lay at more than a limb's own pace (the clip carries the pose it
        // lay in along and lets it fade over its first moments).
        engine.step(STEP);
        engine.step(STEP * 0.999);
        let first = engine.pose(actor).unwrap();
        let (jump, which) = (0..BODIES).map(|i| (length(sub(first[i].0, lying[i].0)), i)).fold((0.0, 0), |a, b| if b.0 > a.0 { b } else { a });
        // (3 cm until the fifth round. With its arms at rest a body falls with its elbows bent and lies so: a hand of
        // it then moves up to 3.2 cm in the get-up's first two steps, a hand's own pace of a metre a second.)
        assert!(jump < 0.04, "{how}: the get-up began with a jump of {jump} m (body {which})");
        let (mut lowest, mut t, mut when, mut which) = (f32::MAX, 0.0f32, 0.0f32, 0usize);
        while t < seconds + 0.3 {
            engine.step(STEP);
            t += STEP;
            for (i, f) in engine.pose(actor).unwrap().iter().enumerate() {
                if f.0[2] - floor[2] < lowest {
                    (lowest, when, which) = (f.0[2] - floor[2], t, i);
                }
            }
        }
        println!("{how}: lowest body {which} at {lowest:.3} m, {when:.2} s into the get-up; it lay with its lowest at {:.3} m", lying.iter().map(|f| f.0[2] - floor[2]).fold(f32::MAX, f32::min));
        assert_eq!(engine.state(actor, 1.0).unwrap()[34], 2.0, "{how}: the get-up is over after its {seconds} s");
        assert!(engine.broken(actor).is_none(), "{:?}", engine.broken(actor));
        let up = engine.pose(actor).unwrap();
        let (hips, head) = (up[0].0[2] - floor[2], up[3].0[2] - floor[2]);
        assert!(hips > 0.85 * hips_standing && head > hips + 0.35, "{how}: after the get-up its hips are {hips} m and its head {head} m over the floor");
        assert!(lowest > -0.08, "{how}: a body went {lowest} m under the floor during the get-up");
        let went = (up[0].0[0] - lying[0].0[0]).hypot(up[0].0[1] - lying[0].0[1]);
        assert!(went < 1.2, "{how}: the get-up carried the hips {went} m away");
        println!("{how}: clip {clip}, {seconds:.2} s, up with its hips at {hips:.2} m, {went:.2} m from where it lay, lowest {lowest:.3} m");
        // A fresh agent in the pose the clip ends in keeps its balance.
        engine.renew(actor, 0.4, Some(&up.to_vec())).expect("a fresh agent as it stands");
        assert_eq!(engine.state(actor, 1.0).unwrap()[34], 0.0, "a fresh agent has no get-up");
        assert!(!engine.get_up_stop(actor), "nothing to stop");
        engine.balance(actor, None).unwrap();
        run(engine, 3.0);
        let state = engine.state(actor, 1.0).unwrap();
        let hips = engine.pose(actor).unwrap()[0].0[2] - floor[2];
        assert!(state[1] == 0.0 && hips > 0.8 * hips_standing, "{how}: three seconds after the get-up its hips are {hips} m over the floor (fallen: {})", state[1]);
        assert!(engine.destroy(actor));
    }
    assert_ne!(clips[0], clips[1], "one fell on its front and one on its back: each has its own clip");

    // Stopped half way, the body is its physics' again and falls.
    let actor = engine.spawn(body, &standing(&bones, [floor[0], floor[1], floor[2] - low], 0.0), None, 0.3).expect("the actor");
    engine.set_world(actor, Some([floor[0], floor[1], floor[2], 40.0]), None).unwrap();
    engine.relax(actor, -1.0, -1.0).unwrap();
    run(engine, 4.0);
    let (seconds, _) = engine.get_up(actor, None).expect("the get-up");
    run(engine, seconds * 0.6);
    let half = engine.pose(actor).unwrap()[3].0[2] - floor[2];
    assert!(engine.get_up_stop(actor), "a get-up under way is stopped");
    run(engine, 2.5);
    let after = engine.pose(actor).unwrap()[3].0[2] - floor[2];
    assert!(after < half - 0.2 || after < 0.5, "stopped with its head at {half} m, the body's head is at {after} m 2.5 s later: it should have fallen");
    assert!(engine.broken(actor).is_none());
    assert!(engine.destroy(actor));
    assert!(engine.destroy_body(body));
}

/// A rotation by `w` (rad/s, world axes) for `dt` seconds.
fn turned(w: V3, dt: f32) -> Q {
    let angle = length(w) * dt;
    if angle < 1e-9 {
        return IDENTITY;
    }
    let axis = scale(w, 1.0 / length(w));
    let (s, c) = (angle * 0.5).sin_cos();
    [axis[0] * s, axis[1] * s, axis[2] * s, c]
}

/// The game's colliders, played by this test: each does in a step exactly what it was told (`drive`), unless the
/// test pushes it, and the engine's body gets what they were pushed by (`feel`).
/// (Called at the end of the one ordered test.)
fn colliders_follow_and_feel(engine: &mut Engine) {
    use nldelirium::bridge::Seen;
    let bones = skeleton(1.0);
    let (body, _, weight, low) = engine.create_body(bones.clone(), BodyOptions::default()).expect("the body");
    let masses = engine.masses(body).expect("the colliders' masses");
    assert!(masses.iter().all(|m| *m > 0.05), "every collider weighs something: {masses:?}");
    let sum: f32 = masses.iter().sum();
    assert!((sum - weight).abs() < 0.01 * weight, "the colliders weigh {sum} kg, the body {weight}");
    assert!(masses[0] > masses[7] * 3.0, "the hips' collider ({}) is heavier than a hand's ({})", masses[0], masses[7]);

    // A tick as the game runs it: 66 a second, not the engine's 60.
    let dt = 0.015f32;
    let start = standing(&bones, [10.0, 5.0, 2.0 - low], 20.0);
    let actor = engine.spawn(body, &start, None, 0.3).expect("the actor");
    engine.set_world(actor, Some([10.0, 5.0, 2.0, 40.0]), None).unwrap();
    engine.balance(actor, None).unwrap();
    // Centres of mass off their frames' origins, as a limb's collider has it.
    let centres = [[0.06f32, 0.02, -0.03]; BODIES];
    engine.set_centres(actor, centres).expect("the centres");
    // Never seen: every collider is put in place.
    let first = engine.drive(actor, dt, None, 20.0, 0.25).expect("the first commands");
    assert!(first.iter().all(|c| c[6] == 1.0 && c[..6] == [0.0; 6]), "colliders never seen are put in place");
    let mut seen: Vec<Seen> = engine.pose(actor).unwrap().iter().map(|f| Seen { pos: f.0, rot: f.1, vel: [0.0; 3], spin: [0.0; 3] }).collect();
    // Followed for two seconds while the body balances, then with a shot's stagger: no collider is pushed, so the
    // engine's body gets nothing, and each collider ends every tick where the body was.
    let mut worst = (0.0f32, 0.0f32);
    for tick in 0..200 {
        let (total, which) = engine.feel(actor, seen.clone(), 0.05, 0.35).expect("feeling");
        assert!(total == 0.0 && which == -1, "tick {tick}: colliders nobody touched pushed the body by {total} N s (collider {which})");
        if tick == 100 {
            let chest = engine.pose(actor).unwrap()[2].0;
            engine.shot(actor, add(chest, [-3.0, 0.0, 0.0]), [1.0, 0.0, 0.0], 181.0, 25.0, "*", 0.0).expect("a shot");
        }
        engine.step(dt);
        let pose = engine.pose(actor).unwrap();
        let sent = engine.drive(actor, dt, None, 20.0, 0.25).expect("the commands");
        for i in 0..BODIES {
            let c = sent[i];
            assert_eq!(c[6], 0.0, "tick {tick}: collider {i} was put in place again");
            let (v, w) = ([c[0], c[1], c[2]], qrot(seen[i].rot, [c[3], c[4], c[5]]));
            let rot = qnorm(qmul(turned(w, dt), seen[i].rot));
            let com = add(add(seen[i].pos, qrot(seen[i].rot, centres[i])), scale(v, dt));
            seen[i] = Seen { pos: sub(com, qrot(rot, centres[i])), rot, vel: v, spin: w };
            worst.0 = worst.0.max(length(sub(seen[i].pos, pose[i].0)));
            worst.1 = worst.1.max(angle_between(seen[i].rot, pose[i].1));
        }
    }
    assert!(worst.0 < 2e-3 && worst.1 < 0.2, "a collider ended a tick {} m and {} degrees from the body", worst.0, worst.1);
    assert!(engine.destroy(actor));

    // A body in the air with nothing under it: every collider pushed by 0.5 m/s is the whole body pushed by 0.5 m/s.
    let actor = engine.spawn(body, &standing(&bones, [0.0, 0.0, 50.0], 0.0), None, 0.4).expect("an actor in the air");
    engine.set_centres(actor, centres).unwrap();
    engine.drive(actor, dt, None, 20.0, 0.25).unwrap();
    let mut seen: Vec<Seen> = engine.pose(actor).unwrap().iter().map(|f| Seen { pos: f.0, rot: f.1, vel: [0.0; 3], spin: [0.0; 3] }).collect();
    engine.feel(actor, seen.clone(), 0.05, 0.35).unwrap();
    engine.step(STEP);
    let sent = engine.drive(actor, STEP, None, 20.0, 0.25).unwrap();
    let before = engine.state(actor, 1.0).unwrap();
    for i in 0..BODIES {
        let c = sent[i];
        let w = qrot(seen[i].rot, [c[3], c[4], c[5]]);
        // Told to go at v; something made it go 0.5 m/s faster along x.
        seen[i] = Seen { pos: seen[i].pos, rot: seen[i].rot, vel: add([c[0], c[1], c[2]], [0.5, 0.0, 0.0]), spin: w };
    }
    let (total, which) = engine.feel(actor, seen.clone(), 0.05, 0.35).expect("feeling a push");
    assert!((total - 0.5 * weight).abs() < 0.02 * weight, "0.5 m/s on every collider is {} N s for a body of {weight} kg, not {total}", 0.5 * weight);
    let heaviest = (0..BODIES).max_by(|a, b| masses[*a].total_cmp(&masses[*b])).unwrap() as i32;
    assert_eq!(which, heaviest, "the heaviest collider got the most");
    engine.step(STEP);
    engine.step(STEP);
    let after = engine.state(actor, 1.0).unwrap();
    let gained = after[17] - before[17];
    assert!((gained - 0.5).abs() < 0.08, "the body's speed along x changed by {gained} m/s for colliders pushed by 0.5");
    assert!(engine.broken(actor).is_none());
    // A change under the gate is no push.
    engine.drive(actor, STEP, None, 20.0, 0.25).unwrap();
    for s in &mut seen {
        s.vel = [0.0, 0.01, 0.0];
        s.spin = [0.0; 3];
    }
    let slow: Vec<Seen> = seen.iter().map(|s| Seen { vel: [0.0; 3], ..*s }).collect();
    engine.feel(actor, slow, 0.05, 0.35).unwrap();
    engine.drive(actor, STEP, Some(&seen.iter().map(|s| (s.pos, s.rot)).collect::<Vec<_>>()), 20.0, 0.25).unwrap();
    let (total, which) = engine.feel(actor, seen.clone(), 0.05, 0.35).unwrap();
    assert!(total == 0.0 && which == -1, "a change of 0.01 m/s is under the gate ({total} N s)");
    // Colliders that are gone (the game removed them: they read as nothing, at the world's origin) are no push
    // either, however they were told to move.
    let poses: Vec<Frame> = seen.iter().map(|s| (add(s.pos, [0.0, 0.0, 0.05]), s.rot)).collect();
    engine.drive(actor, STEP, Some(&poses), 20.0, 0.25).unwrap();
    let gone: Vec<Seen> = (0..BODIES).map(|_| Seen { pos: [0.0; 3], rot: IDENTITY, vel: [0.0; 3], spin: [0.0; 3] }).collect();
    let (total, which) = engine.feel(actor, gone, 0.05, 0.35).unwrap();
    assert!(total == 0.0 && which == -1, "colliders that are gone pushed the body by {total} N s");
    assert!(engine.destroy(actor));

    // A pull: a standing body's hand goes to where it is pulled, and the pull ends when told.
    let at = [-20.0f32, 8.0, 1.0];
    let actor = engine.spawn(body, &standing(&bones, [at[0], at[1], at[2] - low], 0.0), None, 0.5).expect("the actor");
    engine.set_world(actor, Some([at[0], at[1], at[2], 40.0]), None).unwrap();
    engine.balance(actor, None).unwrap();
    run(engine, 1.0);
    let hand = engine.pose(actor).unwrap()[11].0;
    let target = add(hand, [0.25, -0.1, 0.3]);
    assert!(engine.drag(actor, target, None, None, 1500.0, 1500.0).is_err(), "a pull with no part and no point");
    let part = engine.drag(actor, target, None, Some(hand), 1500.0, 1500.0).expect("the pull");
    assert!((17..=20).contains(&part), "the part nearest the right hand is {part}");
    for _ in 0..90 {
        // The target is given again every tick, as the game does while a player holds on.
        assert_eq!(engine.drag(actor, target, None, None, 1500.0, 1500.0).unwrap(), part);
        engine.step(STEP);
    }
    let pulled = engine.pose(actor).unwrap()[11].0;
    assert!(length(sub(pulled, target)) < 0.2, "the hand is {} m from where it is pulled after 1.5 s (it started {} m away)", length(sub(pulled, target)), length(sub(hand, target)));
    assert!(engine.undrag(actor) && !engine.undrag(actor), "a pull ends once");
    engine.thrown_at(actor, add(pulled, [3.0, 0.0, 0.5]), [-8.0, 0.0, 0.0], true, true).expect("something thrown at it");
    run(engine, 0.5);
    assert!(engine.broken(actor).is_none(), "{:?}", engine.broken(actor));
    assert!(engine.destroy(actor));
    assert!(engine.destroy_body(body));
}

/// Several bodies due a step are stepped on the pool's threads: each still stands and steps as often as alone.
/// (Called at the end of the one ordered test.)
fn bodies_step_side_by_side(engine: &mut Engine) {
    let bones = skeleton(1.0);
    let (body, _, _, low) = engine.create_body(bones.clone(), BodyOptions::default()).expect("the body");
    let mut actors = vec![];
    for k in 0..5 {
        let at = [3.0 * k as f32, -7.0, 2.0];
        let actor = engine.spawn(body, &standing(&bones, [at[0], at[1], at[2] - low], 30.0 * k as f32), None, 0.2 + 0.1 * k as f32).expect("an actor");
        engine.set_world(actor, Some([at[0], at[1], at[2], 20.0]), None).unwrap();
        engine.balance(actor, None).unwrap();
        actors.push((actor, at));
    }
    let mut steps = 0;
    for _ in 0..120 {
        steps += engine.step(STEP);
    }
    assert_eq!(steps, 5 * 120, "every body stepped every time");
    for (actor, at) in &actors {
        let hips = engine.pose(*actor).unwrap()[0].0;
        assert!(engine.broken(*actor).is_none());
        assert!(hips[2] - at[2] > 0.75, "a body's hips are {} m over its floor after 2 s", hips[2] - at[2]);
        assert!((hips[0] - at[0]).hypot(hips[1] - at[1]) < 0.5, "a body wandered off");
    }
    // On a computer with four threads or more the pool was made (and the module pinned); on a smaller one there is none.
    let cores = std::thread::available_parallelism().map_or(1, |n| n.get());
    assert_eq!(nldelirium::bridge::threads(), (cores / 2).clamp(1, 6), "the pool's threads");
    // One after another gives the same count; and what side by side saves (shown with --nocapture).
    let clock = std::time::Instant::now();
    for _ in 0..120 {
        engine.step(STEP);
    }
    let together = clock.elapsed().as_secs_f64() / 120.0;
    engine.side_by_side = false;
    assert_eq!(engine.step(STEP), 5);
    let clock = std::time::Instant::now();
    for _ in 0..120 {
        engine.step(STEP);
    }
    let apart = clock.elapsed().as_secs_f64() / 120.0;
    println!("five bodies a step: {:.0} us side by side on {} threads, {:.0} us one after another", together * 1e6, nldelirium::bridge::threads(), apart * 1e6);
    engine.side_by_side = true;
    for (actor, _) in actors {
        assert!(engine.destroy(actor));
    }
    assert!(engine.destroy_body(body));
}

#[test]
fn ground_is_two_triangles_a_cell_facing_up() {
    let heights = [0.0f32, 0.0, 0.0, 0.0, 0.5, 0.0, 0.0, 0.0, 0.0];
    let g = Ground { x0: 1.0, y0: 2.0, cell: 0.5, nx: 3, ny: 3, heights: &heights };
    let (verts, tris) = nldelirium::bridge::mesh(&g).unwrap();
    assert_eq!((verts.len(), tris.len()), (27, 24));
    for t in tris.chunks(3) {
        let p = |i: u32| [verts[i as usize * 3], verts[i as usize * 3 + 1], verts[i as usize * 3 + 2]];
        let n = cross(sub(p(t[1]), p(t[0])), sub(p(t[2]), p(t[0])));
        assert!(n[2] > 0.0, "a triangle of the ground faces down");
    }
    assert!(nldelirium::bridge::mesh(&Ground { x0: 0.0, y0: 0.0, cell: 0.5, nx: 3, ny: 3, heights: &heights[..8] }).is_err());
    assert!(nldelirium::bridge::mesh(&Ground { x0: 0.0, y0: 0.0, cell: 0.0, nx: 3, ny: 3, heights: &heights }).is_err());
}
