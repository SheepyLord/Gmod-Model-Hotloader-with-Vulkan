//! Vectors and quaternions as plain arrays, and Source's angles.
//!
//! Garry's Mod and Delirium Physics share one space but for the unit: Z up, right handed, inches against metres.
//! A quaternion is (x, y, z, w). Source's QAngle is (pitch, yaw, roll) in degrees, the rotation
//! Rz(yaw) Ry(pitch) Rx(roll), whose columns are an entity's forward, left and up.

pub type V3 = [f32; 3];
pub type Q = [f32; 4];

pub const INCH: f32 = 0.0254;
pub const IDENTITY: Q = [0.0, 0.0, 0.0, 1.0];

pub fn add(a: V3, b: V3) -> V3 {
    [a[0] + b[0], a[1] + b[1], a[2] + b[2]]
}

pub fn sub(a: V3, b: V3) -> V3 {
    [a[0] - b[0], a[1] - b[1], a[2] - b[2]]
}

pub fn scale(a: V3, k: f32) -> V3 {
    [a[0] * k, a[1] * k, a[2] * k]
}

pub fn cross(a: V3, b: V3) -> V3 {
    [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
}

pub fn dot(a: V3, b: V3) -> f32 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

pub fn length(a: V3) -> f32 {
    dot(a, a).sqrt()
}

pub fn lerp(a: V3, b: V3, t: f32) -> V3 {
    [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t]
}

pub fn qmul(a: Q, b: Q) -> Q {
    [
        a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1],
        a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0],
        a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3],
        a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2],
    ]
}

pub fn qconj(q: Q) -> Q {
    [-q[0], -q[1], -q[2], q[3]]
}

pub fn qnorm(q: Q) -> Q {
    let l = (q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3]).sqrt();
    if !(l > 1e-12) || !l.is_finite() {
        return IDENTITY;
    }
    [q[0] / l, q[1] / l, q[2] / l, q[3] / l]
}

/// v' = q v q*: a vector of the frame q maps from, in the frame it maps to.
pub fn qrot(q: Q, v: V3) -> V3 {
    let u = [q[0], q[1], q[2]];
    let t = scale(cross(u, v), 2.0);
    add(add(v, scale(t, q[3])), cross(u, t))
}

/// Between two rotations by the short way, normalised (the steps are a sixtieth of a second apart: a straight
/// blend is as good as an arc there).
/// The shortest turn that takes the unit vector `from` to the unit vector `to`.
pub fn qarc(from: V3, to: V3) -> Q {
    let d = dot(from, to);
    if d < -0.999_999 {
        let mut axis = cross(from, [1.0, 0.0, 0.0]);
        if length(axis) < 1e-3 {
            axis = cross(from, [0.0, 1.0, 0.0]);
        }
        let a = scale(axis, 1.0 / length(axis));
        return [a[0], a[1], a[2], 0.0];
    }
    let c = cross(from, to);
    qnorm([c[0], c[1], c[2], 1.0 + d])
}

/// `v` at length 1 (zero stays zero).
pub fn unit(v: V3) -> V3 {
    let l = length(v);
    if l > 1e-9 { scale(v, 1.0 / l) } else { [0.0; 3] }
}

pub fn qnlerp(a: Q, b: Q, t: f32) -> Q {
    let d = a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3];
    let s = if d < 0.0 { -1.0 } else { 1.0 };
    qnorm([
        a[0] + (b[0] * s - a[0]) * t,
        a[1] + (b[1] * s - a[1]) * t,
        a[2] + (b[2] * s - a[2]) * t,
        a[3] + (b[3] * s - a[3]) * t,
    ])
}

/// The rotation that takes rotation `a` to rotation `b` in `dt` seconds, as an angular velocity (rad/s, world axes).
pub fn spin(a: Q, b: Q, dt: f32) -> V3 {
    let mut d = qmul(b, qconj(a));
    if d[3] < 0.0 {
        d = [-d[0], -d[1], -d[2], -d[3]];
    }
    let s = (d[0] * d[0] + d[1] * d[1] + d[2] * d[2]).sqrt();
    if s < 1e-9 || !(dt > 0.0) {
        return [0.0; 3];
    }
    let angle = 2.0 * s.atan2(d[3]);
    scale([d[0] / s, d[1] / s, d[2] / s], angle / dt)
}

/// Rotation `q` turned on by the rotation vector `r` (radians, world axes).
pub fn turned(q: Q, r: V3) -> Q {
    let angle = length(r);
    if !(angle > 1e-9) || !angle.is_finite() {
        return q;
    }
    let (s, c) = (angle * 0.5).sin_cos();
    let axis = scale(r, s / angle);
    qnorm(qmul([axis[0], axis[1], axis[2], c], q))
}

/// `v` no longer than `most`.
pub fn capped(v: V3, most: f32) -> V3 {
    let l = length(v);
    if l > most && l > 0.0 { scale(v, most / l) } else { v }
}

/// Source's angles (degrees) as a quaternion.
pub fn angles_quat(pitch: f32, yaw: f32, roll: f32) -> Q {
    let h = std::f32::consts::PI / 360.0;
    let (sp, cp) = (pitch * h).sin_cos();
    let (sy, cy) = (yaw * h).sin_cos();
    let (sr, cr) = (roll * h).sin_cos();
    [sr * cp * cy - cr * sp * sy, cr * sp * cy + sr * cp * sy, cr * cp * sy - sr * sp * cy, cr * cp * cy + sr * sp * sy]
}

/// And back: pitch, yaw, roll in degrees.
pub fn quat_angles(q: Q) -> V3 {
    let [x, y, z, w] = q;
    let (m00, m10, m20) = (1.0 - 2.0 * (y * y + z * z), 2.0 * (x * y + z * w), 2.0 * (x * z - y * w));
    let (m01, m11, m21) = (2.0 * (x * y - z * w), 1.0 - 2.0 * (x * x + z * z), 2.0 * (y * z + x * w));
    let m22 = 1.0 - 2.0 * (x * x + y * y);
    let xy = (m00 * m00 + m10 * m10).sqrt();
    let d = 180.0 / std::f32::consts::PI;
    if xy > 0.001 {
        [(-m20).atan2(xy) * d, m10.atan2(m00) * d, m21.atan2(m22) * d]
    } else {
        [(-m20).atan2(xy) * d, (-m01).atan2(m11) * d, 0.0]
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn close(a: f32, b: f32) -> bool {
        (a - b).abs() < 1e-3
    }

    #[test]
    fn angles_give_source_axes() {
        // Yaw 90 turns forward (+X) to +Y; pitch 90 turns it down (-Z); roll 90 turns left (+Y) up (+Z).
        let f = qrot(angles_quat(0.0, 90.0, 0.0), [1.0, 0.0, 0.0]);
        assert!(close(f[0], 0.0) && close(f[1], 1.0) && close(f[2], 0.0), "{f:?}");
        let f = qrot(angles_quat(90.0, 0.0, 0.0), [1.0, 0.0, 0.0]);
        assert!(close(f[0], 0.0) && close(f[1], 0.0) && close(f[2], -1.0), "{f:?}");
        let l = qrot(angles_quat(0.0, 0.0, 90.0), [0.0, 1.0, 0.0]);
        assert!(close(l[0], 0.0) && close(l[1], 0.0) && close(l[2], 1.0), "{l:?}");
    }

    #[test]
    fn angles_round_trip() {
        for &(p, y, r) in &[(0.0f32, 0.0f32, 0.0f32), (10.0, 20.0, 30.0), (-45.0, 170.0, -120.0), (80.0, -95.0, 15.0), (-89.0, 1.0, 179.0)] {
            let a = quat_angles(angles_quat(p, y, r));
            let (q1, q2) = (angles_quat(p, y, r), angles_quat(a[0], a[1], a[2]));
            let d = (q1[0] * q2[0] + q1[1] * q2[1] + q1[2] * q2[2] + q1[3] * q2[3]).abs();
            assert!(d > 0.9999, "{p} {y} {r} came back as {a:?}");
        }
    }

    #[test]
    fn spin_is_the_rate_of_turn() {
        let w = spin(IDENTITY, angles_quat(0.0, 9.0, 0.0), 0.1);
        assert!(close(w[0], 0.0) && close(w[1], 0.0) && close(w[2], 90f32.to_radians()), "{w:?}");
        assert_eq!(spin(IDENTITY, IDENTITY, 0.1), [0.0; 3]);
    }

    #[test]
    fn turned_is_spin_run_for_a_time() {
        let a = angles_quat(10.0, 20.0, 30.0);
        let w = [0.3, -1.1, 2.0];
        let b = turned(a, scale(w, 0.02));
        let back = spin(a, b, 0.02);
        assert!(close(back[0], w[0]) && close(back[1], w[1]) && close(back[2], w[2]), "{back:?}");
        assert_eq!(turned(a, [0.0; 3]), a);
        assert!(close(length(capped([3.0, 4.0, 0.0], 2.5)), 2.5));
        assert_eq!(capped([3.0, 4.0, 0.0], 6.0), [3.0, 4.0, 0.0]);
    }

    #[test]
    fn blends_take_the_short_way() {
        let a = angles_quat(0.0, 10.0, 0.0);
        let b = angles_quat(0.0, 30.0, 0.0);
        let neg = [-b[0], -b[1], -b[2], -b[3]];
        let m = quat_angles(qnlerp(a, neg, 0.5));
        assert!(close(m[1], 20.0), "{m:?}");
    }
}
