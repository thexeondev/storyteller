base: usize,

const GameAssembly = @This();
const std = @import("std");
const assert = std.debug.assert;

const nt = @import("nt.zig");
const common = @import("common.zig");
const Interception = @import("Interception.zig");

pub const Offsets = @import("GameAssembly/Offsets.zig");

pub const LoadError = error{LoadDllFailed};

pub var instance: GameAssembly = undefined; // populated by `load`
pub var offsets: *const Offsets = undefined; // populated by `load`
pub const offsets_per_version: []const Offsets.Entry = @import("offsets");

const unsupported_version_message = unsupported_version_message: {
    var message: [:0]const u8 = "Unsupported version (timestamp: 0x{X})\nSupported versions: ";

    message = message ++ offsets_per_version[0].version;
    for (offsets_per_version[1..]) |*o| {
        message = message ++ ", " ++ o.version;
    }

    break :unsupported_version_message message;
};

pub fn load(syscall: *nt.Syscall) LoadError!void {
    const w = std.os.windows;

    switch (w.ntdll.LdrLoadDll(
        null, // DllPath
        null, // DllCharacteristics
        &.initZ(&.{ 'G', 'a', 'm', 'e', 'A', 's', 's', 'e', 'm', 'b', 'l', 'y', '.', 'd', 'l', 'l' }),
        @ptrCast(&instance.base),
    )) {
        .SUCCESS => {},
        else => |status| return syscall.fail(error.LoadDllFailed, status),
    }

    const pe_header_offset: *u32 = @ptrFromInt(instance.base + 0x3C);
    const timestamp: *u32 = @ptrFromInt(instance.base + pe_header_offset.* + 8);

    for (offsets_per_version) |*entry| {
        if (entry.offsets.timestamp != timestamp.*) continue;

        offsets = &entry.offsets;
        break;
    } else {
        common.fatal(unsupported_version_message, .{timestamp.*});
    }
}

pub const String = opaque {
    pub fn allocZ(content: [*:0]const u8) *String {
        const ptrToStringAnsi: *const fn ([*:0]const u8) callconv(.c) *String =
            @ptrFromInt(offsets.general.offset(.@"System.Runtime.InteropServices.Marshal::PtrToStringAnsi"));

        return ptrToStringAnsi(content);
    }

    pub fn slice(string: *const String) []const u16 {
        const len = @as(*u32, @ptrFromInt(@intFromPtr(string) + 16)).*;
        return @as([*]u16, @ptrFromInt(@intFromPtr(string) + 20))[0..len];
    }

    pub fn format(string: *const String, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        try writer.print("{f}", .{std.unicode.fmtUtf16Le(string.slice())});
    }
};

pub const Assets = opaque {
    pub fn setLoginSettingByJson(json: [:0]const u8) void {
        const setLoginSettingByJsonImpl: *const fn (*const String) callconv(.c) void =
            @ptrFromInt(offsets.general.offset(.@"Foundation.Assets::SetLoginSettingByJson"));
        setLoginSettingByJsonImpl(.allocZ(json.ptr));
    }
};

pub const RsaUtil = opaque {
    pub fn setPublicRsaKey(rsa: *anyopaque) void {
        const statics: **anyopaque = @ptrFromInt(offsets.general.offset(.static_table));
        @as(**anyopaque, @ptrFromInt(@intFromPtr(statics.*) +
            offsets.general.@"Foundation.RSAUtil::PublicRsaKey")).* = rsa;
    }
};

pub const Vector3 = extern struct {
    x: f32,
    y: f32,
    z: f32,

    pub fn splat(value: f32) Vector3 {
        return .{ .x = value, .y = value, .z = value };
    }
};

pub const Quaternion = extern struct {
    x: f32,
    y: f32,
    z: f32,
    w: f32,

    pub fn multiply(a: Quaternion, b: Quaternion) Quaternion {
        return .{
            .w = a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
            .x = a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
            .y = a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
            .z = a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
        };
    }

    pub fn fromX(rad: f32) Quaternion {
        const h = rad * 0.5;
        return .{ .x = @sin(h), .y = 0.0, .z = 0.0, .w = @cos(h) };
    }

    pub fn fromY(rad: f32) Quaternion {
        const h = rad * 0.5;
        return .{ .x = 0.0, .y = @sin(h), .z = 0.0, .w = @cos(h) };
    }

    pub fn fromZ(rad: f32) Quaternion {
        const h = rad * 0.5;
        return .{ .x = 0.0, .y = 0.0, .z = @sin(h), .w = @cos(h) };
    }
};

pub const AssetPath = opaque {
    pub fn getHash(path: *AssetPath) u64 {
        const ptr: *u64 = @ptrFromInt(@intFromPtr(path) + 8);
        return ptr.*;
    }
};

pub const CharacterModelComponent = opaque {
    pub var get_unknown_movement_vector: ?Interception.Preserved = null;

    pub fn getUnknownMovementVector(comp: *CharacterModelComponent, retstr: *Vector3) void {
        const entry_address = if (get_unknown_movement_vector) |*interception|
            interception.original_fn_entry
        else
            offsets.custom_avatar.?.offset(.@"CharacterModelComponent::GetUnknownMovementVector");

        const actualFn: *const fn (*Vector3, *CharacterModelComponent) callconv(.c) void =
            @ptrFromInt(entry_address);

        actualFn(retstr, comp);
    }

    pub fn getModelPrefabFullPath(comp: *CharacterModelComponent) *AssetPath {
        return @ptrFromInt(@intFromPtr(comp) +
            offsets.custom_avatar.?.@"CharacterModelComponent.ModelPrefabFullPath");
    }

    pub fn getPosition(comp: *CharacterModelComponent) Vector3 {
        const actualFn: *const fn (*Vector3, *CharacterModelComponent) callconv(.c) void =
            @ptrFromInt(offsets.custom_avatar.?.offset(.@"CharacterModelComponent::get_Position"));

        var result: Vector3 = undefined;
        actualFn(&result, comp);

        return result;
    }

    pub fn setPosition(comp: *CharacterModelComponent, value: *Vector3) void {
        const actualFn: *const fn (*CharacterModelComponent, *Vector3) callconv(.c) void =
            @ptrFromInt(offsets.custom_avatar.?.offset(.@"CharacterModelComponent::set_Position"));

        actualFn(comp, value);
    }

    pub fn getFaceDir(comp: *CharacterModelComponent) f32 {
        const actualFn: *const fn (*CharacterModelComponent) callconv(.c) f32 =
            @ptrFromInt(offsets.custom_avatar.?.offset(.@"CharacterModelComponent::get_FaceDir"));

        return actualFn(comp);
    }
};

pub const AmLegIk = opaque {
    pub var set_foot_control_param: ?Interception.Preserved = null;

    pub fn setFootControlParam(
        ik: *AmLegIk,
        foot_index: i32,
        target_pos: *Vector3,
        target_rot: *Quaternion,
    ) void {
        const entry_address = if (set_foot_control_param) |*interception|
            interception.original_fn_entry
        else
            offsets.custom_avatar.?.offset(.@"AMLegIK::SetFootControlParam");

        const actualFn: *const fn (*AmLegIk, i32, *Vector3, *Quaternion) callconv(.c) void =
            @ptrFromInt(entry_address);

        actualFn(ik, foot_index, target_pos, target_rot);
    }

    pub fn getDeltaTime(ik: *AmLegIk) f32 {
        const dt: *f32 = @ptrFromInt(
            @intFromPtr(ik) + offsets.custom_avatar.?.@"AMLegIK.deltaTime",
        );
        return dt.*;
    }

    pub fn getAnimator(ik: *AmLegIk) *Animator {
        const ani: **Animator = @ptrFromInt(
            @intFromPtr(ik) + offsets.custom_avatar.?.@"AMLegIK.animator",
        );
        return ani.*;
    }
};

pub const Animator = opaque {
    pub const BoneOverrideData = extern struct {
        path_hash: u32,
        flags: u32 = 1,
        padding: u64 = 0,
        translation: Vector3,
        padding0: f32 = 0,
        rotation: Quaternion,
        scale: Vector3 = .splat(1),
        padding1: f32 = 0,

        comptime {
            assert(@sizeOf(BoneOverrideData) == 64);
        }
    };

    pub fn addBoneTransformOverrides(ani: *Animator, data: []const BoneOverrideData) void {
        const actualFn: *const fn (*Animator, [*]const BoneOverrideData, u32) callconv(.c) void =
            @ptrFromInt(offsets.custom_avatar.?.offset(.@"UnityEngine.Animator::AddBoneTransformOverrides"));

        actualFn(ani, data.ptr, @intCast(data.len));
    }

    pub fn clearBoneTransformOverrides(ani: *Animator) void {
        const actualFn: *const fn (*Animator) callconv(.c) void =
            @ptrFromInt(offsets.custom_avatar.?.offset(.@"UnityEngine.Animator::ClearBoneTransformOverrides"));

        actualFn(ani);
    }

    pub fn computeBonePathHash(ani: *Animator, bone: *Transform) u32 {
        const actualFn: *const fn (*Animator, *Transform) callconv(.c) u32 =
            @ptrFromInt(offsets.custom_avatar.?.offset(.@"UnityEngine.Animator::ComputeBonePathHash"));

        return actualFn(ani, bone);
    }

    pub fn getAvatarRoot(ani: *Animator) *Transform {
        const actualFn: *const fn (*Animator) callconv(.c) *Transform =
            @ptrFromInt(offsets.custom_avatar.?.offset(.@"UnityEngine.Animator::get_avatarRoot"));

        return actualFn(ani);
    }

    pub fn getGameObject(ani: *Animator) *GameObject {
        const actualFn: *const fn (*Animator) callconv(.c) *GameObject =
            @ptrFromInt(offsets.custom_avatar.?.offset(.@"UnityEngine.Component::get_gameObject"));

        return actualFn(ani);
    }
};

pub const Transform = opaque {
    pub fn getName(t: *Transform) *const String {
        const actualFn: *const fn (*Transform) callconv(.c) *const String =
            @ptrFromInt(offsets.custom_avatar.?.offset(.@"UnityEngine.Object::get_name"));

        return actualFn(t);
    }

    pub fn getParent(t: *Transform) ?*Transform {
        const actualFn: *const fn (*Transform) callconv(.c) ?*Transform =
            @ptrFromInt(offsets.custom_avatar.?.offset(.@"UnityEngine.Transform::get_Parent"));

        return actualFn(t);
    }

    pub fn getChildCount(t: *Transform) i32 {
        const actualFn: *const fn (*Transform) callconv(.c) i32 =
            @ptrFromInt(offsets.custom_avatar.?.offset(.@"UnityEngine.Transform::get_childCount"));

        return actualFn(t);
    }

    pub fn getChild(t: *Transform, index: i32) *Transform {
        const actualFn: *const fn (*Transform, i32) callconv(.c) *Transform =
            @ptrFromInt(offsets.custom_avatar.?.offset(.@"UnityEngine.Transform::GetChild"));

        return actualFn(t, index);
    }
};

pub const GameObject = opaque {
    pub fn getTransform(go: *GameObject) *Transform {
        const actualFn: *const fn (*GameObject) callconv(.c) *Transform =
            @ptrFromInt(offsets.custom_avatar.?.offset(.@"UnityEngine.GameObject::get_transform"));

        return actualFn(go);
    }
};
