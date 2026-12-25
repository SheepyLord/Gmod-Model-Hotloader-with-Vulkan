//! A hosted actor against a made-up game with joints (ADR 0310): 18 bodies held together by ball joints at the
//! child bones' origins, as Source's ragdoll has them, on a floor with friction, with a wall and a hand that holds
//! one body. The game's solver is soft on purpose (few passes, the floor last), like the real one. Each tick is
//! what the Lua side does: `sync` the game's bodies, `step`, `lead`, and the game's own step.
//!
//! The first hosted `sync` and `lead` passed every trial against a game without joints and failed in the game: a
//! body that had fallen never came to rest. Against this game the same code let a lying body's energy creep up, a
//! standing body wander and a body lifted by its chest fly apart; these tests are what it has to pass now.
//!
//! And what the physics gun does with a hosted body (ADR 0321): the game holds the point aimed at on the beam's end
//! (a `Beam`, as active_drive.lua's hold) while the engine keeps the body's balance, until the beam outruns it; a
//! body the beam lifts; a carried body set down again.

use nldelirium::bridge::{BODIES, BodyOptions, Bone, Engine, Frame, Seen};
use nldelirium::math::*;

/// Name, parent, bind place (metres), physical body, engine part, engine joint.
const SKELETON: &[(&str, i32, [f32; 3], i32, i32, i32)] = &[
    ("Pelvis", -1, [0.0, 0.0, 0.93], 0, 0, 0),
    ("Spine", 0, [0.0, 0.0, 0.98], -1, 7, -1),
    ("Spine1", 1, [0.0, 0.0, 1.05], 1, 8, -1),
    ("Spine2", 2, [0.0, 0.0, 1.13], -1, 9, -1),
    ("Spine4", 3, [0.0, 0.0, 1.22], 2, 10, 10),
    ("Neck1", 4, [0.0, 0.0, 1.36], -1, 11, 11),
    ("Head1", 5, [0.0, 0.0, 1.44], 3, 12, 12),
    ("L_Clavicle", 4, [0.0, 0.02, 1.33], 4, 13, 13),
    ("L_UpperArm", 7, [0.0, 0.14, 1.32], 5, 14, 14),
    ("L_Forearm", 8, [0.0, 0.22, 1.08], 6, 15, 15),
    ("L_Hand", 9, [0.0, 0.30, 0.86], 7, 16, 16),
    ("L_Finger", 10, [0.0, 0.32, 0.78], -1, -1, -1),
    ("R_Clavicle", 4, [0.0, -0.02, 1.33], 8, 17, 17),
    ("R_UpperArm", 12, [0.0, -0.14, 1.32], 9, 18, 18),
    ("R_Forearm", 13, [0.0, -0.22, 1.08], 10, 19, 19),
    ("R_Hand", 14, [0.0, -0.30, 0.86], 11, 20, 20),
    ("L_Thigh", 0, [0.0, 0.08, 0.90], 12, 1, 1),
    ("L_Calf", 16, [0.0, 0.08, 0.50], 13, 2, 2),
    ("L_Foot", 17, [0.0, 0.08, 0.08], 14, 3, 3),
    ("L_Toe", 18, [0.12, 0.08, 0.02], -1, -1, -1),
    ("R_Thigh", 0, [0.0, -0.08, 0.90], 15, 4, 4),
    ("R_Calf", 20, [0.0, -0.08, 0.50], 16, 5, 5),
    ("R_Foot", 21, [0.0, -0.08, 0.08], 17, 6, 6),
];

fn skeleton() -> Vec<Bone> {
    SKELETON
        .iter()
        .enumerate()
        .map(|(b, &(_, parent, pos, physics, part, joint))| Bone { parent, pos, rot: angles_quat(7.0 * b as f32, 23.0 * b as f32, -11.0 * b as f32), part, joint, physics })
        .collect()
}

fn standing(bones: &[Bone], at: V3) -> Vec<Frame> {
    let mut out = vec![([0.0f32; 3], IDENTITY); BODIES];
    for b in bones.iter().filter(|b| b.physics >= 0) {
        out[b.physics as usize] = (add(at, b.pos), qnorm(b.rot));
    }
    out
}

fn inv3(m: [[f32; 3]; 3]) -> [[f32; 3]; 3] {
    let c = |i: usize, j: usize| m[(i + 1) % 3][(j + 1) % 3] * m[(i + 2) % 3][(j + 2) % 3] - m[(i + 1) % 3][(j + 2) % 3] * m[(i + 2) % 3][(j + 1) % 3];
    let det = m[0][0] * c(0, 0) + m[0][1] * c(0, 1) + m[0][2] * c(0, 2);
    let mut out = [[0.0f32; 3]; 3];
    for i in 0..3 {
        for j in 0..3 {
            out[j][i] = c(i, j) / det;
        }
    }
    out
}

/// The game's side: a jointed ragdoll under no gravity of its own (the engine's is in what it is told to do).
struct Game {
    pos: Vec<V3>,
    rot: Vec<Q>,
    /// Each body's centre of mass's velocity, and its spin (world axes).
    vel: Vec<V3>,
    spin: Vec<V3>,
    mass: [f32; BODIES],
    inertia: [f32; BODIES],
    centre: [V3; BODIES],
    parent: [Option<usize>; BODIES],
    anchor: [V3; BODIES],
    radius: [f32; BODIES],
    floor: f32,
    wall: Option<f32>,
    held: Option<(usize, V3)>,
    beam: Option<Beam>,
}

/// The physics gun's hold on one body, as active_drive.lua's D.After puts it on after the engine's word: the body is
/// given the velocity that takes a point of it (`at`, in its own frame) to the beam's end (`to`), HOLD_RATE of the
/// way a second and no faster than `most`, and keeps HOLD_SPIN of its spin. The body stays one of the game's: its
/// joints draw the others along and are drawn on by them.
#[derive(Clone, Copy)]
struct Beam {
    body: usize,
    at: V3,
    to: V3,
    most: f32,
}
const HOLD_RATE: f32 = 14.0;
const HOLD_SPIN: f32 = 0.5;

impl Game {
    fn new(bones: &[Bone], frames: &[Frame], mass: [f32; BODIES]) -> Game {
        let bone_of: Vec<usize> = (0..BODIES).map(|i| bones.iter().position(|b| b.physics == i as i32).unwrap()).collect();
        let (mut parent, mut anchor, mut centre) = ([None; BODIES], [[0.0f32; 3]; BODIES], [[0.0f32; 3]; BODIES]);
        for i in 0..BODIES {
            let mut at = bones[bone_of[i]].parent;
            while at >= 0 {
                let p = &bones[at as usize];
                if p.physics >= 0 {
                    parent[i] = Some(p.physics as usize);
                    anchor[i] = qrot(qconj(qnorm(p.rot)), sub(bones[bone_of[i]].pos, p.pos));
                    break;
                }
                at = p.parent;
            }
        }
        // A body's centre of mass: halfway to its first child body, or a little along its own length.
        for i in 0..BODIES {
            let b = &bones[bone_of[i]];
            let to = match (0..BODIES).find(|&c| parent[c] == Some(i)) {
                Some(c) => scale(sub(bones[bone_of[c]].pos, b.pos), 0.5),
                None => [0.0, 0.0, if i == 3 { 0.06 } else { -0.03 }],
            };
            centre[i] = qrot(qconj(qnorm(b.rot)), to);
        }
        let mut radius = [0.07f32; BODIES];
        (radius[0], radius[1], radius[2], radius[3]) = (0.11, 0.11, 0.12, 0.10);
        for i in [7usize, 11, 14, 17] {
            radius[i] = 0.05;
        }
        let mut game = Game {
            pos: frames.iter().map(|f| f.0).collect(),
            rot: frames.iter().map(|f| f.1).collect(),
            vel: vec![[0.0; 3]; BODIES],
            spin: vec![[0.0; 3]; BODIES],
            mass,
            inertia: mass.map(|m| m * 0.012),
            centre,
            parent,
            anchor,
            radius,
            floor: 0.0,
            wall: None,
            held: None,
            beam: None,
        };
        // Its floor: where the feet's spheres stand as the body was put.
        game.floor = game.com(14)[2] - game.radius[14];
        game
    }
    fn com(&self, i: usize) -> V3 {
        add(self.pos[i], qrot(self.rot[i], self.centre[i]))
    }
    fn seen(&self) -> Vec<Seen> {
        (0..BODIES).map(|i| Seen { pos: self.pos[i], rot: self.rot[i], vel: self.vel[i], spin: self.spin[i] }).collect()
    }
    fn apply(&mut self, told: &[[f32; 7]; BODIES]) {
        for i in 0..BODIES {
            assert_eq!(told[i][6], 0.0, "body {i} had no word");
            self.vel[i] = [told[i][0], told[i][1], told[i][2]];
            self.spin[i] = qrot(self.rot[i], [told[i][3], told[i][4], told[i][5]]);
        }
    }
    /// How far apart the worst joint is.
    fn apart(&self) -> f32 {
        (0..BODIES).filter_map(|i| self.parent[i].map(|p| length(sub(add(self.pos[p], qrot(self.rot[p], self.anchor[i])), self.pos[i])))).fold(0.0, f32::max)
    }
    fn energy(&self) -> f32 {
        (0..BODIES).map(|i| 0.5 * self.mass[i] * dot(self.vel[i], self.vel[i]) + 0.5 * self.inertia[i] * dot(self.spin[i], self.spin[i])).sum()
    }
    fn lowest(&self) -> f32 {
        (0..BODIES).map(|i| self.com(i)[2] - self.radius[i] - self.floor).fold(f32::MAX, f32::min)
    }
    /// Where the point the beam has is now.
    fn beamed(&self) -> V3 {
        let b = self.beam.expect("a beam");
        add(self.pos[b.body], qrot(self.rot[b.body], b.at))
    }
    fn step(&mut self, dt: f32) {
        if let Some(b) = self.beam {
            let v = capped(scale(sub(b.to, self.beamed()), HOLD_RATE), b.most);
            self.vel[b.body] = v;
            self.spin[b.body] = scale(self.spin[b.body], HOLD_SPIN);
        }
        if let Some((k, at)) = self.held {
            self.vel[k] = scale(sub(at, self.com(k)), 1.0 / dt);
            self.spin[k] = [0.0; 3];
        }
        let free = |held: Option<(usize, V3)>, i: usize, m: f32| if held.is_some_and(|h| h.0 == i) { 0.0 } else { 1.0 / m };
        for _ in 0..4 {
            for i in 0..BODIES {
                let Some(p) = self.parent[i] else { continue };
                let (joint, end) = (add(self.pos[p], qrot(self.rot[p], self.anchor[i])), self.pos[i]);
                let (rp, rc) = (sub(joint, self.com(p)), sub(end, self.com(i)));
                let gap = add(sub(add(self.vel[i], cross(self.spin[i], rc)), add(self.vel[p], cross(self.spin[p], rp))), scale(sub(end, joint), 0.2 / dt));
                let (mp, mc) = (free(self.held, p, self.mass[p]), free(self.held, i, self.mass[i]));
                let (ip, ic) = (free(self.held, p, self.inertia[p]), free(self.held, i, self.inertia[i]));
                let mut k = [[0.0f32; 3]; 3];
                for r in 0..3 {
                    for c in 0..3 {
                        let d = if r == c { 1.0 } else { 0.0 };
                        k[r][c] = (mp + mc) * d + ip * (dot(rp, rp) * d - rp[r] * rp[c]) + ic * (dot(rc, rc) * d - rc[r] * rc[c]);
                    }
                }
                let inv = inv3(k);
                let j = scale([dot(inv[0], gap), dot(inv[1], gap), dot(inv[2], gap)], -1.0);
                self.vel[i] = add(self.vel[i], scale(j, mc));
                self.spin[i] = add(self.spin[i], scale(cross(rc, j), ic));
                self.vel[p] = sub(self.vel[p], scale(j, mp));
                self.spin[p] = sub(self.spin[p], scale(cross(rp, j), ip));
            }
            for i in (0..BODIES).filter(|&i| !self.held.is_some_and(|h| h.0 == i)) {
                let gap = self.com(i)[2] - self.radius[i] - self.floor;
                let least = (-gap / dt).min(if gap < 0.0 { -gap * 0.2 / dt } else { f32::MAX });
                if self.vel[i][2] < least {
                    let took = least - self.vel[i][2];
                    self.vel[i][2] = least;
                    let along = [self.vel[i][0], self.vel[i][1], 0.0];
                    let l = length(along);
                    if l > 1e-6 {
                        self.vel[i] = sub(self.vel[i], scale(along, (0.8 * took).min(l) / l));
                    }
                }
                if let Some(x) = self.wall {
                    let gap = x - (self.com(i)[0] + self.radius[i]);
                    if self.vel[i][0] > gap / dt {
                        self.vel[i][0] = (gap / dt).max(0.0).min(self.vel[i][0]);
                    }
                }
            }
        }
        for i in 0..BODIES {
            let c = add(self.com(i), scale(self.vel[i], dt));
            self.rot[i] = turned(self.rot[i], scale(self.spin[i], dt));
            self.pos[i] = sub(c, qrot(self.rot[i], self.centre[i]));
        }
    }
}

const TICK: f32 = 0.015;

/// One tick with what the Lua side passes (active_drive.lua's D.*, in the module's units).
fn tick(engine: &mut Engine, actor: u32, game: &mut Game) {
    engine.sync(actor, game.seen(), 1.0, 0.05 * INCH, 0.5f32.to_radians(), 0.02 * INCH, 0.1f32.to_radians()).expect("sync");
    engine.step(TICK);
    assert!(engine.broken(actor).is_none(), "{:?}", engine.broken(actor));
    let told = engine.lead(actor, TICK, None, 1200.0 * INCH, 2400f32.to_radians(), 30.0 * INCH, 360f32.to_radians()).expect("lead");
    game.apply(&told);
    game.step(TICK);
}

/// Runs for `seconds`; returns the most energy the game's bodies had and the furthest a joint came apart.
fn run(engine: &mut Engine, actor: u32, game: &mut Game, seconds: f32) -> (f32, f32) {
    let (mut energy, mut apart) = (0.0f32, 0.0f32);
    for _ in 0..(seconds / TICK).round() as usize {
        tick(engine, actor, game);
        energy = energy.max(game.energy());
        apart = apart.max(game.apart());
    }
    (energy, apart)
}

struct Trial {
    engine: Engine,
    body: u32,
    bones: Vec<Bone>,
    at: V3,
}

impl Trial {
    fn new() -> Trial {
        let mut engine = Engine::open(None).expect("the engine");
        let bones = skeleton();
        let (body, _, _, low) = engine.create_body(bones.clone(), BodyOptions::default()).expect("the body");
        Trial { engine, body, bones, at: [3.0, -2.0, -low] }
    }
    /// A hosted actor standing on the engine's floor, and the game's bodies of it with the game's floor `over`
    /// metres over where their feet stand.
    fn actor(&mut self, over: f32) -> (u32, Game, V3) {
        let start = standing(&self.bones, self.at);
        let actor = self.engine.spawn(self.body, &start, None, 0.3).unwrap();
        self.engine.set_world(actor, Some([self.at[0], self.at[1], 0.0, 50.0]), None).unwrap();
        self.engine.balance(actor, None).unwrap();
        let mut game = Game::new(&self.bones, &start, self.engine.masses(self.body).unwrap());
        game.floor += over;
        self.engine.set_centres(actor, game.centre).unwrap();
        self.engine.host(actor, true).unwrap();
        (actor, game, start[0].0)
    }
    fn state(&self, actor: u32) -> (bool, bool) {
        let s = self.engine.state(actor, 2.0).unwrap();
        (s[0] > 0.0, s[1] > 0.0)
    }
}

/// One tick of a body that is led to a pose that is not the engine's physics (a get-up's clip, a fresh agent's
/// stance): the engine moves by itself and only looks at the game's bodies, which follow at the slower pace.
fn follow(engine: &mut Engine, actor: u32, game: &mut Game) -> f32 {
    let (_, _, far) = engine.sync(actor, game.seen(), 0.0, 0.05 * INCH, 0.5f32.to_radians(), 0.02 * INCH, 0.1f32.to_radians()).expect("sync");
    engine.step(TICK);
    assert!(engine.broken(actor).is_none(), "{:?}", engine.broken(actor));
    let told = engine.lead(actor, TICK, None, 260.0 * INCH, 520f32.to_radians(), 30.0 * INCH, 360f32.to_radians()).expect("lead");
    game.apply(&told);
    game.step(TICK);
    far
}

fn along(a: V3, b: V3) -> f32 {
    ((a[0] - b[0]).powi(2) + (a[1] - b[1]).powi(2)).sqrt()
}

#[test]
fn a_hosted_body_stands_and_keeps_its_balance_when_shot() {
    let mut t = Trial::new();
    let (actor, mut game, start) = t.actor(0.0);
    let (_, apart) = run(&mut t.engine, actor, &mut game, 6.0);
    assert_eq!(t.state(actor), (true, false), "it stands");
    assert!(along(game.pos[0], start) < 0.15 && (game.pos[0][2] - start[2]).abs() < 0.06, "where it stood: {:?} from {start:?}", game.pos[0]);
    assert!(game.energy() < 1.0 && apart < 0.04, "at rest, its joints together: {} J, {apart} m", game.energy());
    let at = t.at;
    t.engine.shot(actor, [at[0] - 2.0, at[1], 1.2], [1.0, 0.0, 0.0], 150.0, 60.0, "*", 0.0).unwrap();
    let (energy, apart) = run(&mut t.engine, actor, &mut game, 6.0);
    assert_eq!(t.state(actor), (true, false), "a shot of 60 N s is staggered off");
    assert!(energy > 0.5, "and it was a shot: {energy} J");
    assert!(along(game.pos[0], start) < 0.8 && game.energy() < 1.0 && apart < 0.04, "{:?}, {} J, {apart} m", game.pos[0], game.energy());
}

#[test]
fn a_hosted_body_that_falls_comes_to_rest() {
    let mut t = Trial::new();
    for push in [200.0f32, 420.0] {
        let (actor, mut game, _) = t.actor(0.0);
        run(&mut t.engine, actor, &mut game, 1.0);
        let chest = game.com(2);
        t.engine.push(actor, chest, [push, 0.0, 0.0]).unwrap();
        run(&mut t.engine, actor, &mut game, 6.0);
        assert!(t.state(actor).1, "pushed {push} N s, it fell");
        let lay = game.pos[0];
        // Six seconds on it has not been thrown about again, and it lies where it lay.
        let (energy, apart) = run(&mut t.engine, actor, &mut game, 6.0);
        assert!(energy < 25.0, "pushed {push} N s, it lies: {energy} J at most in its last six seconds");
        assert!(along(game.pos[0], lay) < 0.4 && (game.pos[0][2] - lay[2]).abs() < 0.1, "pushed {push} N s, it stays: {:?} from {lay:?}", game.pos[0]);
        assert!(apart < 0.06 && game.lowest() > -0.01, "its joints together and over the floor: {apart} m, {} m", game.lowest());
        t.engine.destroy(actor);
    }
}

#[test]
fn a_hosted_body_is_seated_on_a_floor_the_game_has_higher() {
    let mut t = Trial::new();
    for over in [0.01f32, 0.03] {
        let (actor, mut game, _) = t.actor(over);
        run(&mut t.engine, actor, &mut game, 3.0);
        let (seat, ..) = t.engine.seated(actor).unwrap();
        assert!(seat >= over && seat <= over + 0.03, "the game's floor {over} m over the engine's: the body is seated {seat} m lower");
        let was = game.pos[0];
        // A brief foot correction can occur just after three seconds on
        // Linux. Bound the excursion in that transition as well as checking
        // the full five seconds of rest at the same threshold on both OSes.
        #[cfg(target_os = "linux")]
        {
            let (correction, _) = run(&mut t.engine, actor, &mut game, 2.0);
            assert!(correction < 1.5 && game.energy() < 0.5 && along(game.pos[0], was) < 0.02,
                    "unstable floor correction: {correction} J");
        }
        let (energy, _) = run(&mut t.engine, actor, &mut game, 5.0);
        assert_eq!(t.state(actor), (true, false));
        assert!(along(game.pos[0], was) < 0.05 && energy < 0.5, "and stands still: {:?} from {was:?}, {energy} J", game.pos[0]);
        assert!(game.lowest().abs() < 0.005, "on the game's floor: {} m", game.lowest());
        t.engine.destroy(actor);
    }
    // The engine's ground over the game's floor: nothing to seat, the feet stand that much over the floor.
    let (actor, mut game, start) = t.actor(-0.04);
    run(&mut t.engine, actor, &mut game, 2.0);
    let (energy, _) = run(&mut t.engine, actor, &mut game, 4.0);
    assert_eq!(t.engine.seated(actor).unwrap().0, 0.0);
    assert!(along(game.pos[0], start) < 0.06 && energy < 0.5 && game.lowest() > 0.02, "{:?}, {energy} J, {} m", game.pos[0], game.lowest());
}

#[test]
fn a_hosted_body_keeps_to_a_wall_and_a_hand_of_the_games() {
    let mut t = Trial::new();
    // A wall only the game knows, 35 cm ahead: pushed at it, no body passes it.
    let (actor, mut game, _) = t.actor(0.0);
    game.wall = Some(t.at[0] + 0.35);
    run(&mut t.engine, actor, &mut game, 1.0);
    let chest = game.com(2);
    t.engine.push(actor, chest, [150.0, 0.0, 0.0]).unwrap();
    let mut ahead = f32::MIN;
    for _ in 0..(5.0 / TICK) as usize {
        tick(&mut t.engine, actor, &mut game);
        ahead = (0..BODIES).map(|i| game.com(i)[0] + game.radius[i]).fold(ahead, f32::max);
    }
    assert!(ahead <= t.at[0] + 0.3505 && ahead > t.at[0] + 0.25, "it met the wall and stayed before it: {}", ahead - t.at[0]);
    assert!(game.energy() < 3.0 && game.apart() < 0.05, "{} J, {} m", game.energy(), game.apart());
    t.engine.destroy(actor);
    // Held by the chest and lifted 60 cm in two seconds, then let go: it hangs in one piece and comes down.
    let (actor, mut game, _) = t.actor(0.0);
    run(&mut t.engine, actor, &mut game, 1.0);
    let grip = game.com(2);
    let (mut energy, mut apart) = (0.0f32, 0.0f32);
    for n in 0..(4.0 / TICK) as usize {
        let up = (n as f32 * TICK / 2.0).clamp(0.0, 1.0) * 0.6;
        game.held = Some((2, [grip[0], grip[1], grip[2] + up]));
        tick(&mut t.engine, actor, &mut game);
        energy = energy.max(game.energy());
        apart = apart.max(game.apart());
    }
    assert!((game.com(2)[2] - grip[2] - 0.6).abs() < 0.01 && game.lowest() > 0.3, "it hangs: chest {} up, lowest {}", game.com(2)[2] - grip[2], game.lowest());
    assert!(energy < 40.0 && apart < 0.06, "in one piece: {energy} J, {apart} m");
    game.held = None;
    let (_, apart) = run(&mut t.engine, actor, &mut game, 6.0);
    // (It lies on the engine's ground: the engine's shapes are thicker than this game's.)
    assert!(game.energy() < 3.0 && apart < 0.06 && game.lowest() < 0.12 && game.lowest() > -0.01, "let go, it comes down and rests: {} J, {apart} m, {} m", game.energy(), game.lowest());
}

#[test]
fn a_hosted_body_that_fell_gets_up() {
    let mut t = Trial::new();
    let (actor, mut game, start) = t.actor(0.0);
    run(&mut t.engine, actor, &mut game, 1.0);
    let chest = game.com(2);
    t.engine.push(actor, chest, [420.0, 0.0, 0.0]).unwrap();
    run(&mut t.engine, actor, &mut game, 5.0);
    assert!(t.state(actor).1 && game.pos[0][2] < start[2] - 0.5, "it lies: hips {}", game.pos[0][2] - start[2]);
    // The clip, from how the game has it lying: the engine holds every part on it, the game's bodies are led there
    // through their joints.
    let lying: Vec<Frame> = (0..BODIES).map(|i| (game.pos[i], game.rot[i])).collect();
    let (seconds, _) = t.engine.get_up(actor, Some(&lying)).expect("the get-up");
    assert!(!t.engine.hosted(actor), "a get-up is the engine's own motion");
    let (mut apart, mut behind) = (0.0f32, 0.0f32);
    for n in 0..((seconds + 0.3) / TICK) as usize {
        let far = follow(&mut t.engine, actor, &mut game);
        apart = apart.max(game.apart());
        if n as f32 * TICK > 1.0 {
            behind = behind.max(far);
        }
    }
    assert_eq!(t.engine.state(actor, 2.0).unwrap()[34], 2.0, "the clip is over");
    assert!(apart < 0.06 && behind < 0.2 && game.lowest() > -0.01, "led there in one piece, over the floor: {apart} m apart, {behind} m behind, {} m", game.lowest());
    assert!(game.pos[0][2] > start[2] - 0.25, "its hips are up: {}", game.pos[0][2] - start[2]);
    // A fresh agent standing where it hangs, the bodies led to its stance for a moment, then the game's again.
    let hips = game.pos[0];
    let stand = standing(&t.bones, [hips[0] - t.bones[0].pos[0], hips[1] - t.bones[0].pos[1], t.at[2]]);
    t.engine.renew(actor, 0.4, Some(&stand)).unwrap();
    t.engine.balance(actor, None).unwrap();
    for _ in 0..(0.4 / TICK) as usize {
        follow(&mut t.engine, actor, &mut game);
    }
    t.engine.host(actor, true).unwrap();
    let (energy, apart) = run(&mut t.engine, actor, &mut game, 5.0);
    assert_eq!(t.state(actor), (true, false), "on its feet and it keeps its balance");
    assert!((game.pos[0][2] - start[2]).abs() < 0.08 && game.energy() < 1.5 && apart < 0.06, "standing: hips {}, {} J ({energy} at most), {apart} m", game.pos[0][2] - start[2], game.energy());
}

/// A body the host moves by itself for a while (it lies, it hangs, it dies): the engine leaves it out of its steps, and
/// has it again, with a fresh agent, from where the game has it.
#[test]
fn a_paused_actor_is_left_out_of_the_steps_and_taken_up_again() {
    let mut t = Trial::new();
    let (actor, mut game, _) = t.actor(0.0);
    let (other, mut second, _) = t.actor(0.0);
    run(&mut t.engine, actor, &mut game, 1.0);
    run(&mut t.engine, other, &mut second, 0.1);
    assert!(!t.engine.pause(actor, true).unwrap(), "it was not paused");
    let steps = |t: &Trial, id: u32| t.engine.state(id, 2.0).unwrap()[32];
    let (was, theirs) = (steps(&t, actor), steps(&t, other));
    for _ in 0..200 {
        tick(&mut t.engine, other, &mut second);
    }
    assert_eq!(steps(&t, actor), was, "no step of a paused body");
    assert_eq!(steps(&t, other), theirs + 200.0, "every step of the other");
    // One that did not move goes on as it was.
    assert!(t.engine.pause(actor, false).unwrap(), "it was paused");
    run(&mut t.engine, actor, &mut game, 1.0);
    assert_eq!(t.state(actor), (true, false), "still on its feet");
    // Moved meanwhile by the game, a metre on and turned, it stands there with a fresh agent.
    t.engine.pause(actor, true).unwrap();
    let turn = angles_quat(0.0, 50.0, 0.0);
    let hips = game.pos[0];
    for i in 0..BODIES {
        game.pos[i] = add(add(hips, [1.0, 0.4, 0.0]), qrot(turn, sub(game.pos[i], hips)));
        game.rot[i] = qnorm(qmul(turn, game.rot[i]));
        (game.vel[i], game.spin[i]) = ([0.0; 3], [0.0; 3]);
    }
    let there: Vec<Frame> = (0..BODIES).map(|i| (game.pos[i], game.rot[i])).collect();
    t.engine.renew(actor, 0.4, Some(&there)).unwrap();
    assert!(!t.engine.pause(actor, false).unwrap(), "a fresh agent is not paused");
    t.engine.host(actor, true).unwrap();
    t.engine.balance(actor, None).unwrap();
    let here = game.pos[0];
    let (energy, apart) = run(&mut t.engine, actor, &mut game, 5.0);
    assert_eq!(t.state(actor), (true, false), "on its feet where the game had put it");
    assert!(along(game.pos[0], here) < 0.3 && energy < 40.0 && apart < 0.05, "{:?} from {here:?}, {energy} J, {apart} m", game.pos[0]);
    // Nor does a get-up stay paused.
    t.engine.pause(actor, true).unwrap();
    let stand: Vec<Frame> = (0..BODIES).map(|i| (game.pos[i], game.rot[i])).collect();
    t.engine.get_up(actor, Some(&stand)).unwrap();
    assert!(!t.engine.pause(actor, false).unwrap(), "a get-up steps");
    assert!(t.engine.pause(999, true).is_err());
}

/// The clip's clock is the host's: a slow get-up, a rest on hands and knees, one that sinks back.
#[test]
fn a_get_up_goes_at_the_pace_it_is_given() {
    let mut t = Trial::new();
    let (actor, mut game, _) = t.actor(0.0);
    assert!(t.engine.get_up_pace(actor, Some(1.0)).unwrap().is_none(), "nothing to pace");
    run(&mut t.engine, actor, &mut game, 1.0);
    let chest = game.com(2);
    t.engine.push(actor, chest, [420.0, 0.0, 0.0]).unwrap();
    run(&mut t.engine, actor, &mut game, 5.0);
    let lying: Vec<Frame> = (0..BODIES).map(|i| (game.pos[i], game.rot[i])).collect();
    let (seconds, _) = t.engine.get_up(actor, Some(&lying)).expect("the get-up");
    let at = |t: &mut Trial, pace: Option<f32>| t.engine.get_up_pace(actor, pace).unwrap().expect("a get-up");
    let go = |t: &mut Trial, game: &mut Game, s: f32| for _ in 0..(s / TICK).round() as usize { follow(&mut t.engine, actor, game); };
    assert!((at(&mut t, None).1 - seconds).abs() < 1e-3);
    go(&mut t, &mut game, 0.5);
    let whole = at(&mut t, Some(0.5)).0;
    go(&mut t, &mut game, 1.0);
    let half = at(&mut t, Some(0.0)).0;
    assert!((whole - 0.5).abs() < 0.04 && (half - whole - 0.5).abs() < 0.04, "half as fast: {whole}, then {half}");
    let hips = game.pos[0];
    go(&mut t, &mut game, 1.0);
    let was = game.pos[0];
    go(&mut t, &mut game, 0.5);
    assert_eq!(at(&mut t, Some(-0.8)).0, half, "a pause");
    assert!(length(sub(game.pos[0], was)) < 0.01, "held still: {:?}, {was:?} ({hips:?} when it began)", game.pos[0]);
    go(&mut t, &mut game, 1.0);
    let back = at(&mut t, Some(9.0)).0;
    assert!((half - back - 0.8).abs() < 0.05, "back the way it came: {half} to {back}");
    go(&mut t, &mut game, (seconds - back) / 3.0 + 0.1);
    assert_eq!(t.engine.state(actor, 2.0).unwrap()[34], 2.0, "three times as fast at most, and over");
    assert!(t.engine.get_up_pace(actor, Some(f32::NAN)).is_err());
}

/// The pace a character on its feet is drawn at by the gun, and the hold's own (active.lua's M.GUN_STAND_MOST,
/// active_drive.lua's D.HOLD_MOST: 200 and 1200 inches a second).
const STAND_MOST: f32 = 200.0 * INCH;
const HOLD_MOST: f32 = 1200.0 * INCH;

/// The point of the chest a beam took, in the chest's own frame, and where it is now.
fn grip_of(game: &Game) -> (V3, V3) {
    let at = game.com(2);
    (qrot(qconj(game.rot[2]), sub(at, game.pos[2])), at)
}

/// A standing hosted body the gun has by its chest, as active.lua's gunHold has it: the game holds the point on the
/// beam's end and the engine keeps its balance. After two seconds held still the beam's end goes `far` metres along
/// `dir` at `speed` metres a second (0: at once), the point after it at `most` at the fastest; five seconds of it.
/// Returns whether it left its feet, the fastest its chest went (m/s), the highest its hips rose over where they
/// stood (m), the furthest the point was behind the beam's end (m), and how far from the beam's end it is at last.
fn beamed(t: &mut Trial, dir: V3, far: f32, speed: f32, most: f32) -> (bool, f32, f32, f32, f32) {
    let (actor, mut game, start) = t.actor(0.0);
    run(&mut t.engine, actor, &mut game, 1.0);
    let (at, grip) = grip_of(&game);
    game.beam = Some(Beam { body: 2, at, to: grip, most });
    run(&mut t.engine, actor, &mut game, 2.0);
    assert_eq!(t.state(actor), (true, false), "held still, it stands");
    let (mut fell, mut fastest, mut highest, mut behind) = (false, 0.0f32, 0.0f32, 0.0f32);
    let mut to = grip;
    for n in 0..(5.0 / TICK) as usize {
        let gone = if speed <= 0.0 { far } else { (n as f32 * TICK * speed).min(far) };
        to = add(grip, scale(dir, gone));
        game.beam = Some(Beam { body: 2, at, to, most });
        tick(&mut t.engine, actor, &mut game);
        let (balancing, fallen) = t.state(actor);
        fell |= fallen || !balancing;
        fastest = fastest.max(length(game.vel[2]));
        highest = highest.max(game.pos[0][2] - start[2]);
        behind = behind.max(length(sub(to, game.beamed())));
    }
    let left = length(sub(to, game.beamed()));
    t.engine.destroy(actor);
    (fell, fastest, highest, behind, left)
}

#[test]
fn a_hosted_body_the_gun_holds_keeps_its_feet_until_the_beam_outruns_it() {
    // The physics gun on a body that is on its feet (active.lua's gunHold): the game's physics holds the point aimed
    // at on the beam's end, as it holds a carried body's, and nothing of the engine's is stopped. Held still, it
    // stands where it stood.
    let mut t = Trial::new();
    let (actor, mut game, start) = t.actor(0.0);
    run(&mut t.engine, actor, &mut game, 1.0);
    let (at, grip) = grip_of(&game);
    game.beam = Some(Beam { body: 2, at, to: grip, most: STAND_MOST });
    let (energy, apart) = run(&mut t.engine, actor, &mut game, 4.0);
    assert_eq!(t.state(actor), (true, false), "held still, it stands");
    assert!(along(game.pos[0], start) < 0.1 && (game.pos[0][2] - start[2]).abs() < 0.06, "where it stood: {:?} from {start:?}", game.pos[0]);
    assert!(energy < 1.0 && apart < 0.04 && length(sub(grip, game.beamed())) < 0.02, "at rest, its joints together, the point on the beam's end: {energy} J, {apart} m");
    t.engine.destroy(actor);
    for dir in [[0.0, 1.0, 0.0], [1.0, 0.0, 0.0], [-1.0, 0.0, 0.0]] {
        // The beam's end drawn 2.5 m off at a brisk walk: the point stays with it and the body steps after it.
        let (fell, fastest, highest, behind, left) = beamed(&mut t, dir, 2.5, 1.5, STAND_MOST);
        assert!(!fell && behind < 0.25 && left < 0.1, "drawn along {dir:?} at 1.5 m/s it keeps its feet and the point the beam: fell {fell}, {behind} m behind at most, {left} m at last");
        assert!(fastest < 2.5 && highest < 0.1, "at that pace, on the ground: its chest {fastest} m/s at most, its hips {highest} m up");
        // Faster than it can step, and at once: the point still goes after the beam, and the body loses its feet. It
        // is drawn, not thrown: no faster than the pace a character on its feet is drawn at. (Whether one yank throws
        // it is a chaotic edge: in the sixth round's build 30 of 32 yanks of 2 to 4 m, at these paces and the four
        // ways, threw it, and 2.5 m forward at once did not. So it is asked of four yanks a way, all but one.)
        let mut fell_count = 0;
        for far in [2.5f32, 3.0] {
            for speed in [6.0, 0.0] {
                let (fell, fastest, _, _, left) = beamed(&mut t, dir, far, speed, STAND_MOST);
                fell_count += fell as u32;
                assert!(left < 0.3, "the beam's end {far} m along {dir:?} at {speed} m/s (0: at once): the point comes to the beam: {left} m at last");
                assert!(fastest < STAND_MOST + 1.0, "drawn at a pace it has a chance at: its chest {fastest} m/s at most");
            }
        }
        assert!(fell_count >= 3, "the beam's end 2.5 and 3 m along {dir:?}, at 6 m/s and at once: it cannot keep up and loses its feet, {fell_count} times of 4");
    }
    // Why that pace: at the hold's own, a flick of the gun throws the body.
    let (fell, fastest, highest, _, _) = beamed(&mut t, [0.0, 1.0, 0.0], 2.5, 0.0, HOLD_MOST);
    assert!(fell && fastest > 10.0 && highest > 0.4, "at the hold's own pace: fell {fell}, its chest {fastest} m/s, its hips {highest} m up");
}

#[test]
fn a_hosted_body_the_gun_lifts_is_off_its_feet_though_it_balances() {
    // The beam's end raised 0.8 m: the body is lifted, feet and all, and the engine's balance does not say so.
    // active.lua goes by how high the hips are (M.GUN_LIFTED) and has the character hang from there.
    let mut t = Trial::new();
    let (actor, mut game, start) = t.actor(0.0);
    run(&mut t.engine, actor, &mut game, 1.0);
    let (at, grip) = grip_of(&game);
    let mut apart = 0.0f32;
    for n in 0..(3.0 / TICK) as usize {
        let up = (n as f32 * TICK * 0.5).min(0.8);
        game.beam = Some(Beam { body: 2, at, to: [grip[0], grip[1], grip[2] + up], most: STAND_MOST });
        tick(&mut t.engine, actor, &mut game);
        apart = apart.max(game.apart());
    }
    let feet = game.pos[14][2].min(game.pos[17][2]) - game.floor;
    assert!(game.pos[0][2] - start[2] > 0.5 && feet > 0.4, "lifted: its hips {} m up, its lower foot {feet} m over the floor", game.pos[0][2] - start[2]);
    assert_eq!(t.state(actor), (true, false), "and the engine still has it balancing");
    assert!(apart < 0.06, "in one piece: {apart} m");
}

/// A body the game's hand carries by its chest (active_drive.lua's D.Held) up `lift` metres and down again onto its
/// feet in three seconds, held there a moment and let go to the balance, with a fresh agent (`fresh`) or the one it
/// had; the gun has it by its chest the while. Returns whether it stands five seconds on, and how far its hips are
/// from standing height.
fn set_down(t: &mut Trial, lift: f32, fresh: bool) -> (bool, f32) {
    let (actor, mut game, start) = t.actor(0.0);
    run(&mut t.engine, actor, &mut game, 1.0);
    let (at, grip) = grip_of(&game);
    t.engine.stop_task(actor).unwrap();
    t.engine.send(actor, "stopAllBehaviours").unwrap();
    t.engine.send(actor, "carried start=true hold=false").unwrap();
    for n in 0..(3.6 / TICK) as usize {
        let time = n as f32 * TICK;
        let up = if time < 1.0 { time } else if time < 2.0 { 1.0 } else { (3.0 - time).max(0.0) } * lift;
        game.beam = Some(Beam { body: 2, at, to: [grip[0], grip[1], grip[2] + up], most: HOLD_MOST });
        tick(&mut t.engine, actor, &mut game);
    }
    t.engine.send(actor, "carried start=false").unwrap();
    t.engine.send(actor, "stopAllBehaviours").unwrap();
    game.beam = Some(Beam { body: 2, at, to: grip, most: STAND_MOST });
    if fresh {
        // As a body that got up (active.lua's risen): a fresh agent standing where it hangs, the game's bodies led
        // to its stance for a moment, then the game's again.
        let hips = game.pos[0];
        let stand = standing(&t.bones, [hips[0] - t.bones[0].pos[0], hips[1] - t.bones[0].pos[1], t.at[2]]);
        t.engine.renew(actor, 0.4, Some(&stand)).unwrap();
        t.engine.balance(actor, None).unwrap();
        for _ in 0..(0.4 / TICK) as usize {
            follow(&mut t.engine, actor, &mut game);
        }
        t.engine.host(actor, true).unwrap();
    } else {
        t.engine.balance(actor, None).unwrap();
    }
    run(&mut t.engine, actor, &mut game, 5.0);
    let stands = t.state(actor) == (true, false);
    let off = game.pos[0][2] - start[2];
    t.engine.destroy(actor);
    (stands, off)
}

#[test]
fn a_carried_body_set_down_stands_again_with_a_fresh_agent() {
    // Carried, a body's legs hang where they swung. Set down with the agent it had, the balance finds its feet in
    // some trials and not in others (lifted 5 to 70 cm), and which of them goes by nothing one could tell beforehand:
    // so that is not asserted here. With a fresh agent, as a body that got up gets one, it stands every time
    // (active.lua's gunStand).
    let mut t = Trial::new();
    let mut alone = 0;
    for lift in [0.05f32, 0.2, 0.3, 0.5, 0.7] {
        let (stands, off) = set_down(&mut t, lift, true);
        assert!(stands && off.abs() < 0.08, "carried {lift} m up and set down, with a fresh agent it stands: stands {stands}, hips {off} m");
        alone += set_down(&mut t, lift, false).0 as i32;
    }
    println!("set down with the agent it had, it stood in {alone} of 5");
}

#[test]
fn an_externally_supported_body_uses_the_measured_velocity_at_a_foot_contact() {
    let mut trial = Trial::new();
    let (actor, mut game, _) = trial.actor(0.0);
    tick(&mut trial.engine, actor, &mut game);
    // Deliberately put the feet together while an external support moves the entire body.
    game.pos[14] = game.pos[17];
    let measured = [0.32, -0.17, -0.8];
    game.vel.fill(measured);
    game.spin.fill([0.0; 3]);
    for _ in 0..60 {
        trial.engine.observe(actor, game.seen()).unwrap();
        let state = trial.engine.state(actor, 1.0).unwrap();
        assert!(length(sub([state[17], state[18], state[19]], measured)) < 0.002);
        trial.engine.step(TICK);
        let command = trial.engine.lead(actor, TICK, None, 30.0, 40.0, 1.0, 6.0).unwrap();
        assert!(command.iter().flatten().all(|v| v.is_finite()));
        let parked = vec![Seen { pos: [0.0; 3], rot: IDENTITY, vel: [0.0; 3], spin: [0.0; 3] }; BODIES];
        assert_eq!(trial.engine.feel(actor, parked, 0.0, 0.0).unwrap(), (0.0, -1));
        assert_eq!(command, trial.engine.lead(actor, TICK, None, 30.0, 40.0, 1.0, 6.0).unwrap());
        // These commands were never applied to the supported legs.
    }
    assert!(trial.engine.observe(actor, Vec::new()).is_err());
    trial.engine.host(actor, false).unwrap();
    assert!(trial.engine.observe(actor, game.seen()).is_err());
}

#[test]
fn a_game_driven_head_is_observed_without_injecting_a_second_impulse() {
    let mut t = Trial::new();
    for observed in [0, 1 << 3] {
        let (actor, mut game, _) = t.actor(0.0);
        t.engine.sync(actor, game.seen(), 1.0, 0.0, 0.0, 0.0, 0.0).unwrap();
        t.engine.step(TICK);
        let command = t.engine.lead(actor, TICK, None, 30.0, 40.0, 1.0, 6.0).unwrap();
        game.apply(&command);
        game.vel[3][0] += 4.0;
        let (impulse, body, _) = t.engine.sync_observed(actor, game.seen(), 1.0, 0.05, 0.05, 0.001, 0.001, observed).unwrap();
        if observed == 0 {
            assert!(impulse > 1.0);
            assert_eq!(body, 3);
        } else {
            assert_eq!((impulse, body), (0.0, -1));
        }
    }
}

#[test]
fn a_free_leg_closes_its_joint_error_over_the_actual_host_tick() {
    let mut trial = Trial::new();
    for dt in [1.0 / 120.0, TICK] {
        let (actor, mut game, _) = trial.actor(0.0);
        let target: Vec<Frame> = game.pos.iter().copied().zip(game.rot.iter().copied()).collect();
        let mut sample = |game: &Game| {
            trial.engine.observe(actor, game.seen()).unwrap();
            trial.engine.lead(actor, dt, Some(&target), 30.0, 40.0, 1.0, 6.0).unwrap()
        };
        let before = sample(&game);
        let foot = 17;
        let displacement = 0.004;
        game.pos[foot][0] += displacement;
        let after = sample(&game);
        let correction = after[foot][0] - before[foot][0];
        assert!((correction + 0.3 * displacement / dt).abs() < 0.0001);
        assert_eq!(before[game.parent[foot].unwrap()], after[game.parent[foot].unwrap()]);
    }
}

#[test]
fn recovery_leg_motors_keep_net_momentum_at_both_server_rates() {
    for dt in [1.0 / 120.0, TICK] {
        let mut t = Trial::new();
        let (actor, mut game, _) = t.actor(0.0);
        t.engine.sync(actor, game.seen(), 1.0, 0.0, 0.0, 0.0, 0.0).unwrap();
        t.engine.step(dt);
        let base = t.engine.lead(actor, dt, None, 30.0, 40.0, 1.0, 6.0).unwrap();
        let guided = t.engine.lead_guided(actor, dt, None, 30.0, 40.0, 1.0, 6.0,
            &[(12, [0.0, 1.8, 0.0], 1.0), (13, [0.0, -2.0, 0.0], 1.0)]).unwrap();
        let mut residual = [0.0; 3];
        for (i, (raw, sent)) in base.iter().zip(&guided).enumerate() {
            residual = add(residual, scale([sent[0]-raw[0], sent[1]-raw[1], sent[2]-raw[2]], game.mass[i]));
        }
        assert!(length(residual) < 0.002);
        let swing_change = 65.0 * dt;
        assert!((guided[12][4]-swing_change).abs() < 0.0001 && (guided[13][4]+swing_change).abs() < 0.0001);
        assert_ne!(base[14][..3], guided[14][..3]);
        game.apply(&guided);
        let (felt, _, _) = t.engine.sync(actor, game.seen(), 1.0, 0.005, 0.005, 0.001, 0.001).unwrap();
        assert_eq!(felt, 0.0, "the recovery motors are internal");
        assert!(t.engine.lead_guided(actor, dt, None, 30.0, 40.0, 1.0, 6.0, &[(18, [0.0; 3], 0.5)]).is_err());
        t.engine.leg_contacts(actor, false).unwrap();
        let free = t.engine.lead_guided(actor, dt, None, 30.0, 40.0, 1.0, 6.0,
            &[(12, [0.0, 1.8, 0.0], 1.0)]).unwrap();
        assert!((free[12][4] - 1.8).abs() < 0.0001);
    }
}

#[test]
fn neck_tracking_keeps_the_linear_hit_on_its_chest_or_head() {
    let mut t = Trial::new();
    for i in [2usize, 3] {
        let (actor, mut game, _) = t.actor(0.0);
        t.engine.sync(actor, game.seen(), 1.0, 0.0, 0.0, 0.0, 0.0).unwrap();
        t.engine.step(1.0 / 120.0);
        let out = t.engine.lead(actor, 1.0 / 120.0, None, 30.0, 40.0, 1.0, 6.0).unwrap();
        game.apply(&out);
        game.vel[i][0] += 3.0;
        game.spin[i] = [0.2, 1.3, -0.5];
        let (felt, which, _) = t.engine.sync_motors(actor, game.seen(), 1.0, 0.005, 0.005, 0.001, 0.001, 0, 1 << i).unwrap();
        assert!((felt - 3.0 * game.mass[i]).abs() < 0.01);
        assert_eq!(which, i as i32);
    }
}

#[test]
fn adjusted_motor_commands_do_not_hide_an_external_limb_impulse() {
    let mut t = Trial::new();
    for pushed in [false, true] {
        let (actor, mut game, _) = t.actor(0.0);
        t.engine.sync(actor, game.seen(), 1.0, 0.0, 0.0, 0.0, 0.0).unwrap();
        t.engine.step(1.0 / 120.0);
        let mut out = t.engine.lead(actor, 1.0 / 120.0, None, 30.0, 40.0, 1.0, 6.0).unwrap();
        for c in &mut out { c[0] -= 0.4; c[2] -= 0.1; c[4] *= 0.5; }
        let mut bad = out;
        bad[17][0] = f32::NAN;
        assert!(t.engine.accept_lead(actor, &bad).is_err());
        t.engine.accept_lead(actor, &out).unwrap();
        game.apply(&out);
        if pushed { game.vel[7][0] += 3.0; }
        let (felt, part, _) = t.engine.sync_observed(actor, game.seen(), 1.0, 0.005, 0.005, 0.001, 0.001, (1 << 2) | (1 << 3)).unwrap();
        if pushed { assert!(felt > 0.5); assert_eq!(part, 7); } else { assert_eq!((felt, part), (0.0, -1)); }
    }
}

#[test]
fn leg_self_contacts_are_per_actor_and_survive_mode_changes_and_renewal() {
    let mut t = Trial::new();
    let (a, _, _) = t.actor(0.0);
    let (b, _, _) = t.actor(0.0);
    t.engine.host(a, false).unwrap();
    t.engine.host(b, false).unwrap();
    let all = t.engine.leg_contacts(b, true).unwrap();
    let without = t.engine.leg_contacts(a, false).unwrap();
    assert!(without < all && without > 0, "without legs {without}, authored {all}");
    t.engine.host_contacts(a, true, (1 << 21) - 1).unwrap();
    assert_eq!(t.engine.host_contacts(a, false, 0).unwrap(), without);
    t.engine.renew(a, 0.4, None).unwrap();
    assert_eq!(t.engine.host_contacts(a, false, 0).unwrap(), without);
    assert_eq!(t.engine.leg_contacts(a, true).unwrap(), all);
    assert_eq!(t.engine.leg_contacts(b, true).unwrap(), all);
}

#[test]
fn the_game_can_own_self_contacts_for_one_actor_and_return_them() {
    let mut t = Trial::new();
    let (actor, _, _) = t.actor(0.0);
    let (other, _, _) = t.actor(0.0);
    t.engine.step(TICK);
    assert!(t.engine.host_contacts(actor, true, 1 << 21).is_err());
    let normal = t.engine.host_contacts(actor, true, 0).unwrap();
    assert!(normal > 0);
    let legs = t.engine.host_contacts(actor, true, 0b1111110).unwrap();
    assert!(legs <= normal);
    assert_eq!(t.engine.host_contacts(actor, true, (1 << 21) - 1).unwrap(), 0);
    t.engine.step(TICK);
    assert_eq!(t.engine.host_contacts(actor, true, (1 << 21) - 1).unwrap(), 0);
    let restored = t.engine.host_contacts(actor, false, 0).unwrap();
    assert!(restored > 0);
    assert_eq!(t.engine.host_contacts(other, true, 0).unwrap(), restored);
}
