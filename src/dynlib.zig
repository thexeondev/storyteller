const std = @import("std");
const mem = std.mem;
const assert = std.debug.assert;

const common = @import("common.zig");
const fatal = common.fatal;

const GameAssembly = @import("GameAssembly.zig");
const String = GameAssembly.String;

const nt = @import("nt.zig");
const debugging = @import("debugging.zig");
const Interception = @import("Interception.zig");
const Avatar = @import("Avatar.zig");

pub const std_options: std.Options = .{
    .logFn = debugging.logFn,
    .log_level = .debug,
};

const log = std.log.scoped(.storyteller);

pub export fn DllMain(
    _: std.os.windows.HINSTANCE,
    reason: std.os.windows.DWORD,
    _: std.os.windows.LPVOID,
) callconv(.winapi) std.os.windows.BOOL {
    if (reason == 1) {
        debugging.init();

        var syscall: nt.Syscall = .init;
        hookIsLoadMhyBase(&syscall) catch |err| fatal(
            "failed to hook `IsLoadMHYBase`: {t} (NTSTATUS: 0x{X})",
            .{ err, @backingInt(syscall.status) },
        );
    }

    return .TRUE;
}

fn hookIsLoadMhyBase(syscall: *nt.Syscall) !void {
    try GameAssembly.load(syscall);
    try nt.unhookNtdll(syscall);
    _ = try Interception.replace(
        syscall,
        GameAssembly.offsets.general.offset(.IsLoadMHYBase),
        isLoadMhyBaseReplacement,
    );
}

fn isLoadMhyBaseReplacement() callconv(.c) bool {
    var syscall: nt.Syscall = .init;
    if (initPatches(&syscall))
        return false
    else |err|
        fatal(
            "failed to initialize patches: {t} (NTSTATUS: 0x{X})",
            .{ err, @backingInt(syscall.status) },
        );
}

var set_login_setting_by_json: Interception = undefined;
const sdk_public_key = @embedFile("sdk_public_key.xml");

fn initPatches(syscall: *nt.Syscall) !void {
    try nt.unhookNtdll(syscall);
    try initNetworkPatches(syscall);
    try initGameplayPatches(syscall);
    ensureRsaKey();
}

fn initNetworkPatches(syscall: *nt.Syscall) !void {
    set_login_setting_by_json = try .replace(
        syscall,
        GameAssembly.offsets.general.offset(.@"Foundation.Assets::SetLoginSettingByJson"),
        setLoginSettingByJsonReplacement,
    );
    _ = try Interception.replace(
        syscall,
        GameAssembly.offsets.general.offset(.@"MiHoYo.SDK.SDKDelegate.LoadFileDelegate::Invoke"),
        loadFileDelegateInvokeReplacement,
    );
    _ = try Interception.replace(
        syscall,
        GameAssembly.offsets.general.offset(.@"MiHoYo.SDK.DeviceFPManager::GetDeviceFP"),
        getDeviceFpReplacement,
    );

    for (GameAssembly.offsets.general.sdk_rsa_keys) |sdk_rsa_key_offset| {
        const address = GameAssembly.instance.base + sdk_rsa_key_offset;
        @as(**const String, @ptrFromInt(address)).* = .allocZ(sdk_public_key);
    }

    switch (GameAssembly.offsets.general.crypto_str) {
        .prod => |off| {
            var d: [44]u16 = @splat(0);
            for ([_]u16{ 27818, 40348, 47410, 27936, 51394, 33172, 51987, 8709, 44748, 23705, 45753, 21092, 57054, 52661, 369, 62630, 11725, 7496, 36921, 28271, 34880, 52645, 31515, 18214, 3108, 2077, 13490, 25459, 58590, 47504, 15163, 8951, 44748, 23705, 45753, 29284, 57054, 52661, 43266, 17556, 17415, 52254, 32830 }, 0..d.len - 1) |v, i| {
                const b: i16 = @bitCast(@as(u16, @truncate(@subWithOverflow(((i + ((i >> 31) >> 29)) & 0xF8), i).@"0")));
                d[i] = @byteSwap(v >> @as(u4, @intCast(@mod(-11 - b, 16))) | v << @as(u4, @intCast(@mod(b + 11, 16))));
            }
            @as(**const String, @ptrFromInt(GameAssembly.instance.base + off)).* = .allocZ(@ptrCast(&d));
        },
        .beta => |off| {
            var d: [39]u16 = @splat(0);
            for ([_]u16{ 27818, 40348, 47410, 27936, 51394, 33172, 51987, 8709, 44748, 23705, 45753, 21092, 57054, 52661, 369, 62630, 11725, 7496, 36921, 28271, 34880, 52645, 31515, 18214, 3108, 2077, 13490, 25459, 58590, 47504, 15163, 8951, 44748, 23705, 45753, 29284, 57054, 52661 }, 0..d.len - 1) |v, i| {
                const b: i16 = @bitCast(@as(u16, @truncate(@subWithOverflow(((i + ((i >> 31) >> 29)) & 0xF8), i).@"0")));
                d[i] = @byteSwap(v >> @as(u4, @intCast(@mod(-11 - b, 16))) | v << @as(u4, @intCast(@mod(b + 11, 16))));
            }
            @as(**const String, @ptrFromInt(GameAssembly.instance.base + off)).* = .allocZ(@ptrCast(&d));
        },
    }
}

fn initGameplayPatches(syscall: *nt.Syscall) !void {
    for (GameAssembly.offsets.general.dither_alpha_strings) |string_offset| {
        const address = GameAssembly.instance.base + string_offset;
        @as(**String, @ptrFromInt(address)).* = .allocZ("InvalidProperty");
    }

    if (GameAssembly.offsets.custom_avatar) |*ca| {
        GameAssembly.CharacterModelComponent.get_unknown_movement_vector = try .replace(
            syscall,
            ca.offset(.@"CharacterModelComponent::GetUnknownMovementVector"),
            characterModelComponentPerformCustomMovement,
            0x13,
        );

        GameAssembly.AmLegIk.set_foot_control_param = try .replace(
            syscall,
            ca.offset(.@"AMLegIK::SetFootControlParam"),
            amLegIkSetFootControlParamCustom,
            0x14,
        );
    }
}

const jinni_prefab_path_hash: u64 = 15782152840903439929;
const jinni_prefab_path_hash_utf16 = std.unicode.utf8ToUtf16LeStringLiteral("15782152840903439929");
var custom_avatar: Avatar = .init;

fn characterModelComponentPerformCustomMovement(
    vector: *GameAssembly.Vector3,
    comp: *GameAssembly.CharacterModelComponent,
) callconv(.c) void {
    const expected_return_address =
        GameAssembly.offsets.custom_avatar.?.offset(.GetUnknownMovementVector_return_address);

    if (@returnAddress() == expected_return_address) {
        if (comp.getModelPrefabFullPath().getHash() != jinni_prefab_path_hash)
            return comp.getUnknownMovementVector(vector);

        var pos = comp.getPosition();
        const face_dir_degs = comp.getFaceDir();
        const face_dir_rads = std.math.degreesToRadians(face_dir_degs - 90);

        const dir_factor = 0.015;
        const delta_x = @cos(face_dir_rads) * dir_factor;
        const delta_y = -(@sin(face_dir_rads) * dir_factor);

        pos.x += delta_x;
        pos.z += delta_y;
        comp.setPosition(&pos);
        custom_avatar.movement.animate();
    } else {
        return comp.getUnknownMovementVector(vector);
    }
}

fn amLegIkSetFootControlParamCustom(
    ik: *GameAssembly.AmLegIk,
    foot_index: i32,
    target_pos: *GameAssembly.Vector3,
    target_rot: *GameAssembly.Quaternion,
) callconv(.c) void {
    const animator = ik.getAnimator();
    const game_object = animator.getGameObject();

    const root = game_object.getTransform();
    const root_name = root.getName().slice();
    if (std.mem.eql(u16, root_name, jinni_prefab_path_hash_utf16)) {
        if (std.enums.fromInt(Avatar.Movement.Foot, foot_index)) |foot| {
            if (foot == .left) { // logic update must run only once
                custom_avatar.update(ik.getDeltaTime(), animator);
            }

            custom_avatar.movement.adjustFootPositionForIk(foot, target_pos);
        }
    }

    ik.setFootControlParam(foot_index, target_pos, target_rot);
}

const server_public_key: [:0]const u8 = @embedFile("server_public_key.xml");

fn ensureRsaKey() void {
    const rsaCreate: *const fn () callconv(.c) *anyopaque =
        @ptrFromInt(GameAssembly.offsets.general.offset(.@"System.Security.Cryptography.RSA::Create"));
    const rsaFromXmlString: *const fn (*anyopaque, *const String) callconv(.c) void =
        @ptrFromInt(GameAssembly.offsets.general.offset(.@"System.Security.Cryptography.RSA::FromXmlString"));
    const rsa = rsaCreate();
    rsaFromXmlString(rsa, .allocZ(server_public_key.ptr));
    GameAssembly.RsaUtil.setPublicRsaKey(rsa);
}

const login_setting: [:0]const u8 = @embedFile("login_setting.json");

fn setLoginSettingByJsonReplacement(_: *String) callconv(.c) void {
    var syscall: nt.Syscall = .init;
    set_login_setting_by_json.revert(&syscall) catch fatal(
        "failed to revert SetLoginSettingByJson hook (NTSTATUS: 0x{X})",
        .{@backingInt(syscall.status)},
    );
    GameAssembly.Assets.setLoginSettingByJson(login_setting);
    nt.writeExecutable(
        &syscall,
        GameAssembly.offsets.general.offset(.@"Foundation.Assets::SetLoginSettingByJson"),
        &.{0xC3},
    ) catch fatal(
        "failed to nuke SetLoginSettingByJson (NTSTATUS: 0x{X})",
        .{@backingInt(syscall.status)},
    );
}

const server_pc: [:0]const u8 = @embedFile("server_pc.json");

fn loadFileDelegateInvokeReplacement(_: *anyopaque, path: *String) callconv(.c) *String {
    log.info("LoadFileDelegate::Invoke(\"{f}\")", .{std.unicode.fmtUtf16Le(path.slice())});
    return .allocZ(if (mem.eql(
        u16,
        path.slice(),
        std.unicode.utf8ToUtf16LeStringLiteral("Config/server_pc.json"),
    )) server_pc.ptr else "");
}

fn getDeviceFpReplacement(_: *anyopaque) callconv(.c) *String {
    ensureRsaKey();
    return .allocZ("Fapper");
}
