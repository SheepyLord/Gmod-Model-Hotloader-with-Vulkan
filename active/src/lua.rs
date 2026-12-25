//! The part of Lua's C API the module uses, taken from the game's own lua_shared.dll when the module opens.
//!
//! Only calls that cannot raise a Lua error are used on values that came from Lua (types, numbers, strings that are
//! already strings, raw table reads), so no Lua error ever travels through this module's frames; the module itself
//! reports a problem as `false, text`, never by raising.

use std::ffi::{c_char, c_int, c_void};
use std::sync::OnceLock;

pub type State = *mut c_void;
pub type Function = unsafe extern "C-unwind" fn(State) -> c_int;

pub const GLOBALS: c_int = -10002;
pub const TNIL: c_int = 0;
pub const TBOOLEAN: c_int = 1;
pub const TNUMBER: c_int = 3;
pub const TSTRING: c_int = 4;
pub const TTABLE: c_int = 5;

pub struct Api {
    pub gettop: unsafe extern "C-unwind" fn(State) -> c_int,
    pub settop: unsafe extern "C-unwind" fn(State, c_int),
    pub type_of: unsafe extern "C-unwind" fn(State, c_int) -> c_int,
    pub tonumber: unsafe extern "C-unwind" fn(State, c_int) -> f64,
    pub toboolean: unsafe extern "C-unwind" fn(State, c_int) -> c_int,
    pub tolstring: unsafe extern "C-unwind" fn(State, c_int, *mut usize) -> *const c_char,
    pub objlen: unsafe extern "C-unwind" fn(State, c_int) -> usize,
    pub pushnil: unsafe extern "C-unwind" fn(State),
    pub pushnumber: unsafe extern "C-unwind" fn(State, f64),
    pub pushboolean: unsafe extern "C-unwind" fn(State, c_int),
    pub pushlstring: unsafe extern "C-unwind" fn(State, *const c_char, usize),
    pub pushcclosure: unsafe extern "C-unwind" fn(State, Function, c_int),
    pub createtable: unsafe extern "C-unwind" fn(State, c_int, c_int),
    pub rawgeti: unsafe extern "C-unwind" fn(State, c_int, c_int),
    pub rawseti: unsafe extern "C-unwind" fn(State, c_int, c_int),
    pub setfield: unsafe extern "C-unwind" fn(State, c_int, *const c_char),
}

static API: OnceLock<Api> = OnceLock::new();

#[cfg(windows)]
#[link(name = "kernel32")]
unsafe extern "system" {
    fn GetModuleHandleA(name: *const c_char) -> *mut c_void;
    fn GetProcAddress(module: *mut c_void, name: *const c_char) -> *mut c_void;
}

#[cfg(windows)]
fn find(name: &'static [u8]) -> Option<*mut c_void> {
    unsafe {
        let module = GetModuleHandleA(c"lua_shared.dll".as_ptr());
        if module.is_null() {
            return None;
        }
        let p = GetProcAddress(module, name.as_ptr() as *const c_char);
        (!p.is_null()).then_some(p)
    }
}

#[cfg(target_os = "linux")]
#[link(name = "dl")]
unsafe extern "C" {
    fn dlopen(path: *const c_char, flags: c_int) -> *mut c_void;
    fn dlsym(handle: *mut c_void, name: *const c_char) -> *mut c_void;
}

#[cfg(target_os = "linux")]
fn find(name: &'static [u8]) -> Option<*mut c_void> {
    // Match garrysmod_common's linux64 lookups. Only use the game's loaded
    // library. The API and the reference to that library live for the process.
    static LIBRARY: OnceLock<usize> = OnceLock::new();
    let handle = *LIBRARY.get_or_init(|| {
        const LAZY_NOLOAD: c_int = 1 | 4;
        for path in [c"bin/linux64/lua_shared.so", c"bin/linux64/lua_shared_client.so",
                     c"lua_shared.so", c"lua_shared_client.so", c"lua_shared_srv.so"] {
            let handle = unsafe { dlopen(path.as_ptr(), LAZY_NOLOAD) };
            if !handle.is_null() {
                return handle as usize;
            }
        }
        0
    });
    if handle == 0 { return None; }
    let address = unsafe { dlsym(handle as *mut c_void, name.as_ptr().cast()) };
    (!address.is_null()).then_some(address)
}

/// The API of the game this module was loaded into, or none outside a game.
pub fn api() -> Option<&'static Api> {
    if let Some(a) = API.get() {
        return Some(a);
    }
    macro_rules! get {
        ($name:literal) => {
            unsafe { std::mem::transmute::<*mut c_void, _>(find(concat!($name, "\0").as_bytes())?) }
        };
    }
    let api = Api {
        gettop: get!("lua_gettop"),
        settop: get!("lua_settop"),
        type_of: get!("lua_type"),
        tonumber: get!("lua_tonumber"),
        toboolean: get!("lua_toboolean"),
        tolstring: get!("lua_tolstring"),
        objlen: get!("lua_objlen"),
        pushnil: get!("lua_pushnil"),
        pushnumber: get!("lua_pushnumber"),
        pushboolean: get!("lua_pushboolean"),
        pushlstring: get!("lua_pushlstring"),
        pushcclosure: get!("lua_pushcclosure"),
        createtable: get!("lua_createtable"),
        rawgeti: get!("lua_rawgeti"),
        rawseti: get!("lua_rawseti"),
        setfield: get!("lua_setfield"),
    };
    Some(API.get_or_init(|| api))
}

/// What a function hands back to Lua.
pub enum Value {
    Nil,
    Bool(bool),
    Number(f64),
    Text(String),
    Texts(Vec<String>),
}

/// The arguments of one call.
pub struct Stack {
    pub lua: State,
    pub api: &'static Api,
    pub top: c_int,
}

impl Stack {
    pub fn is(&self, index: c_int, kind: c_int) -> bool {
        index <= self.top && unsafe { (self.api.type_of)(self.lua, index) } == kind
    }

    pub fn given(&self, index: c_int) -> bool {
        index <= self.top && unsafe { (self.api.type_of)(self.lua, index) } > TNIL
    }

    pub fn number(&self, index: c_int) -> Result<f64, String> {
        if !self.is(index, TNUMBER) {
            return Err(format!("argument {index} must be a number"));
        }
        Ok(unsafe { (self.api.tonumber)(self.lua, index) })
    }

    pub fn float(&self, index: c_int) -> Result<f32, String> {
        let v = self.number(index)? as f32;
        if v.is_finite() { Ok(v) } else { Err(format!("argument {index} is not a finite number")) }
    }

    pub fn float_or(&self, index: c_int, otherwise: f32) -> Result<f32, String> {
        if self.given(index) { self.float(index) } else { Ok(otherwise) }
    }

    pub fn int(&self, index: c_int) -> Result<i32, String> {
        let v = self.number(index)?;
        if v.is_finite() && v.fract() == 0.0 && v.abs() < 2_147_483_000.0 { Ok(v as i32) } else { Err(format!("argument {index} must be a whole number")) }
    }

    pub fn id(&self, index: c_int) -> Result<u32, String> {
        let v = self.int(index)?;
        if v > 0 { Ok(v as u32) } else { Err(format!("argument {index} is not an id")) }
    }

    pub fn flag(&self, index: c_int) -> bool {
        index <= self.top && unsafe { (self.api.toboolean)(self.lua, index) } != 0
    }

    pub fn text(&self, index: c_int) -> Result<String, String> {
        if !self.is(index, TSTRING) {
            return Err(format!("argument {index} must be a text"));
        }
        let mut len = 0usize;
        let p = unsafe { (self.api.tolstring)(self.lua, index, &mut len) };
        if p.is_null() || len > 4096 {
            return Err(format!("argument {index} is no text, or too long"));
        }
        let bytes = unsafe { std::slice::from_raw_parts(p as *const u8, len) };
        String::from_utf8(bytes.to_vec()).map_err(|_| format!("argument {index} is not UTF-8"))
    }

    pub fn vector(&self, first: c_int) -> Result<[f32; 3], String> {
        Ok([self.float(first)?, self.float(first + 1)?, self.float(first + 2)?])
    }

    /// A table of numbers (its array part), at most `most` of them.
    pub fn numbers(&self, index: c_int, most: usize) -> Result<Vec<f32>, String> {
        if !self.is(index, TTABLE) {
            return Err(format!("argument {index} must be a table of numbers"));
        }
        let n = unsafe { (self.api.objlen)(self.lua, index) };
        if n > most {
            return Err(format!("argument {index} holds {n} numbers, at most {most}"));
        }
        let mut out = Vec::with_capacity(n);
        for i in 1..=n {
            unsafe {
                (self.api.rawgeti)(self.lua, index, i as c_int);
                let ok = (self.api.type_of)(self.lua, -1) == TNUMBER;
                let v = (self.api.tonumber)(self.lua, -1) as f32;
                (self.api.settop)(self.lua, -2);
                if !ok || !v.is_finite() {
                    return Err(format!("argument {index}, entry {i} is not a finite number"));
                }
                out.push(v);
            }
        }
        Ok(out)
    }

    /// Writes numbers into the table at `index`, from entry 1.
    pub fn fill(&self, index: c_int, values: &[f32]) -> Result<(), String> {
        if !self.is(index, TTABLE) {
            return Err(format!("argument {index} must be a table to write into"));
        }
        for (i, v) in values.iter().enumerate() {
            unsafe {
                (self.api.pushnumber)(self.lua, *v as f64);
                (self.api.rawseti)(self.lua, index, i as c_int + 1);
            }
        }
        Ok(())
    }

    /// Pushes the results; returns how many.
    pub fn push(&self, values: &[Value]) -> c_int {
        for v in values {
            unsafe {
                match v {
                    Value::Nil => (self.api.pushnil)(self.lua),
                    Value::Bool(b) => (self.api.pushboolean)(self.lua, *b as c_int),
                    Value::Number(n) => (self.api.pushnumber)(self.lua, *n),
                    Value::Text(s) => (self.api.pushlstring)(self.lua, s.as_ptr() as *const c_char, s.len()),
                    Value::Texts(list) => {
                        (self.api.createtable)(self.lua, list.len() as c_int, 0);
                        for (i, s) in list.iter().enumerate() {
                            (self.api.pushlstring)(self.lua, s.as_ptr() as *const c_char, s.len());
                            (self.api.rawseti)(self.lua, -2, i as c_int + 1);
                        }
                    }
                }
            }
        }
        values.len() as c_int
    }
}
