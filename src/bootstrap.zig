const std = @import("std");
const process = std.process;
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

const common = @import("common.zig");
const fatal = common.fatal;

const exe_names: []const [:0]const u8 = &.{
    "ZenlessZoneZero.exe",
    "ZenlessZoneZeroBeta.exe",
};

const exe_names_utf16: []const [:0]const u16 = exe_names_utf16: {
    var result: [exe_names.len][:0]const u16 = undefined;
    for (&result, exe_names) |*utf16, exe_name|
        utf16.* = std.unicode.utf8ToUtf16LeStringLiteral(exe_name);

    const final = result;
    break :exe_names_utf16 &final;
};

const dll_name: [:0]const u8 = "story.dll";

pub fn main(init: process.Init.Minimal) void {
    const w = std.os.windows;

    var safe_allocator: std.heap.SafeAllocator = .init(std.heap.page_allocator, .{});
    defer _ = safe_allocator.deinit();
    const gpa = safe_allocator.allocator();

    const exe_name_utf16 = exe_name_utf16: for (exe_names, 0..) |exe_name, i| {
        if (fileExists(exe_name))
            break :exe_name_utf16 exe_names_utf16[i];
    } else fatal(
        \\Failed to create game process.
        \\Make sure you've placed teller.exe in the game directory,
        \\near ZenlessZoneZero.exe or ZenlessZoneZeroBeta.exe
    , .{});

    const command_line = collectArgs(gpa, init.args) catch |err|
        fatal("failed to collect command line arguments: {t}", .{err});
    defer gpa.free(command_line);

    var startup_info = std.mem.zeroes(w.STARTUPINFOW);
    var process_info: w.PROCESS.INFORMATION = undefined;

    if (w.kernel32.CreateProcessW(
        exe_name_utf16.ptr, // lpApplicationName
        command_line.ptr, // lpCommandLine
        null, // lpProcessAttributes
        null, // lpThreadAttributes
        .FALSE, // bInheritHandles
        .{ .create_suspended = true }, // dwCreationFlags
        null, // lpEnvironment
        null, // lpCurrentDirectory
        &startup_info, // lpStartupInfo
        &process_info, // lpProcessInformation
    ) == .FALSE) common.fatal(
        \\Failed to create game process
        \\Last error: (0x{X})
    , .{w.GetLastError()});
    defer _ = w.ntdll.NtClose(process_info.hProcess);

    var dll_path_ptr: ?*anyopaque = null;
    var dll_path_len: usize = dll_name.len + 1;

    switch (w.ntdll.NtAllocateVirtualMemory(
        process_info.hProcess, // ProcessHandle
        @ptrCast(&dll_path_ptr), // BaseAddress
        0, // ZeroBits
        &dll_path_len, // RegionSize
        .{ .COMMIT = true, .RESERVE = true }, // AllocationType
        .{ .READWRITE = true }, // Protect
    )) {
        .SUCCESS => {},
        else => |status| fatal(
            "NtAllocateVirtualMemory failed (NTSTATUS=0x{X})",
            .{@backingInt(status)},
        ),
    }

    switch (w.ntdll.NtWriteVirtualMemory(
        process_info.hProcess, // ProcessHandle
        dll_path_ptr, // BaseAddress
        dll_name.ptr, // Buffer
        dll_name.len + 1, // NumberOfBytesToWrite
        null, // NumberOfBytesWritten
    )) {
        .SUCCESS => {},
        else => |status| fatal(
            "NtWriteVirtualMemory failed (NTSTATUS=0x{X})",
            .{@backingInt(status)},
        ),
    }

    var kernel32_handle: w.HANDLE = undefined;
    switch (w.ntdll.LdrGetDllHandle(
        null, // DllPath
        null, // DllCharacteristics
        &.initZ(&.{ 'K', 'e', 'r', 'n', 'e', 'l', '3', '2', '.', 'd', 'l', 'l' }), // DllName
        &kernel32_handle, // DllHandle
    )) {
        .SUCCESS => {},
        else => |status| fatal(
            "failed to obtain kernel32.dll handle (NTSTATUS=0x{X})",
            .{@backingInt(status)},
        ),
    }

    var loadlibrary_a: *anyopaque = undefined;
    switch (w.ntdll.LdrGetProcedureAddress(
        kernel32_handle, // DllHandle
        &.init("LoadLibraryA"), // ProcedureName
        0, // ProcedureNumber
        @ptrCast(&loadlibrary_a), // ProcedureAddress
    )) {
        .SUCCESS => {},
        else => unreachable,
    }

    var loader_thread: w.HANDLE = undefined;
    switch (w.ntdll.NtCreateThreadEx(
        &loader_thread, // ThreadHandle
        w.ACCESS_MASK.Specific.Thread.ALL_ACCESS, // DesiredAccess
        &.{}, // ObjectAttributes
        process_info.hProcess, // ProcessHandle
        @ptrCast(loadlibrary_a), // StartRoutine
        dll_path_ptr, // Argument
        .NONE, // CreateFlags
        0, // ZeroBits
        .default, // StackCommit
        .default, // StackReserve
        null, // AttributeList
    )) {
        .SUCCESS => {},
        else => |status| fatal(
            "failed to create loader thread (NTSTATUS=0x{X})",
            .{@backingInt(status)},
        ),
    }
    defer _ = w.ntdll.NtClose(loader_thread);

    _ = w.ntdll.NtWaitForSingleObject(loader_thread, .FALSE, null);
    _ = w.ntdll.NtResumeThread(process_info.hThread, null);
}

fn collectArgs(gpa: Allocator, process_args: process.Args) ![:0]u16 {
    var list: std.ArrayList(u16) = .empty;
    defer list.deinit(gpa);

    var args_iterator = try process_args.iterateAllocator(gpa);
    defer args_iterator.deinit();
    assert(args_iterator.skip());

    while (args_iterator.next()) |arg| {
        if (list.items.len != 0) try list.append(gpa, ' ');

        const required_len = try std.unicode.calcUtf16LeLen(arg);
        const buffer = try list.addManyAsSlice(gpa, required_len);
        const resulting_len = try std.unicode.utf8ToUtf16Le(buffer, arg);
        assert(required_len == resulting_len);
    }

    return list.toOwnedSliceSentinel(gpa, 0);
}

extern "kernel32" fn GetFileAttributesA([*:0]const u8) callconv(.winapi) u32;

const INVALID_FILE_ATTRIBUTES: u32 = 4294967295;
const FILE_ATTRIBUTE_DIRECTORY: u32 = 16;

fn fileExists(filename: [:0]const u8) bool {
    const attrs = GetFileAttributesA(filename);
    return attrs != INVALID_FILE_ATTRIBUTES and
        (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0;
}
