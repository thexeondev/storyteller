timestamp: u32,
general: General,
custom_avatar: ?CustomAvatar = null,

const Offsets = @This();
const std = @import("std");
const GameAssembly = @import("../GameAssembly.zig");

pub const General = struct {
    IsLoadMHYBase: usize,
    @"System.Runtime.InteropServices.Marshal::PtrToStringAnsi": usize,
    @"Foundation.Assets::SetLoginSettingByJson": usize,
    @"MiHoYo.SDK.SDKDelegate.LoadFileDelegate::Invoke": usize,
    sdk_rsa_keys: []const usize,
    crypto_str: union(enum) {
        prod: usize,
        beta: usize,
    },
    @"MiHoYo.SDK.DeviceFPManager::GetDeviceFP": usize,
    static_table: usize,
    @"System.Security.Cryptography.RSA::Create": usize,
    @"System.Security.Cryptography.RSA::FromXmlString": usize,
    @"Foundation.RSAUtil::PublicRsaKey": usize,
    dither_alpha_strings: []const usize,

    pub const Tag = std.meta.FieldEnum(General);

    pub fn offset(g: *const General, comptime tag: Tag) usize {
        return GameAssembly.instance.base + @field(g, @tagName(tag));
    }
};

pub const CustomAvatar = struct {
    @"CharacterModelComponent::GetUnknownMovementVector": usize,
    GetUnknownMovementVector_return_address: usize,
    @"CharacterModelComponent.ModelPrefabFullPath": usize,
    @"CharacterModelComponent::get_FaceDir": usize,
    @"CharacterModelComponent::get_Position": usize,
    @"CharacterModelComponent::set_Position": usize,
    @"AMLegIK::SetFootControlParam": usize,
    @"AMLegIK.deltaTime": usize,
    @"AMLegIK.animator": usize,
    @"UnityEngine.Object::get_name": usize,
    @"UnityEngine.Transform::get_Parent": usize,
    @"UnityEngine.Transform::get_childCount": usize,
    @"UnityEngine.Transform::GetChild": usize,
    @"UnityEngine.GameObject::get_transform": usize,
    @"UnityEngine.Component::get_gameObject": usize,
    @"UnityEngine.Animator::AddBoneTransformOverrides": usize,
    @"UnityEngine.Animator::ComputeBonePathHash": usize,
    @"UnityEngine.Animator::get_avatarRoot": usize,
    @"UnityEngine.Animator::ClearBoneTransformOverrides": usize,

    pub const Tag = std.meta.FieldEnum(CustomAvatar);

    pub fn offset(ca: *const CustomAvatar, comptime tag: Tag) usize {
        return GameAssembly.instance.base + @field(ca, @tagName(tag));
    }
};

pub const Entry = struct {
    version: []const u8,
    offsets: Offsets,
};
