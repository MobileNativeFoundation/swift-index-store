"""Definitions for handling Bazel repositories used by the swift-index-store."""

load("@bazel_tools//tools/build_defs/repo:http.bzl", "http_archive")

def _maybe(repo_rule, name, **kwargs):
    """
    Executes the given repository rule if it hasn't been executed already.

    Args:
      repo_rule: The repository rule to be executed (e.g., `http_archive`.)
      name: The name of the repository to be defined by the rule.
      **kwargs: Additional arguments passed directly to the repository rule.
    """
    if not native.existing_rule(name):
        repo_rule(name = name, **kwargs)

def swift_index_store_dependencies(bzlmod = False):
    if not bzlmod:
        _maybe(
            http_archive,
            name = "build_bazel_rules_swift",
            sha256 = "28a66ff5d97500f0304f4e8945d936fe0584e0d5b7a6f83258298007a93190ba",
            url = "https://github.com/bazelbuild/rules_swift/releases/download/1.13.0/rules_swift.1.13.0.tar.gz",
        )
        _maybe(
            http_archive,
            name = "build_bazel_rules_apple",
            sha256 = "34c41bfb59cdaea29ac2df5a2fa79e5add609c71bb303b2ebb10985f93fa20e7",
            url = "https://github.com/bazelbuild/rules_apple/releases/download/3.1.1/rules_apple.3.1.1.tar.gz",
        )

    _maybe(
        http_archive,
        name = "StaticIndexStore",
        url = "https://github.com/keith/StaticIndexStore/releases/download/6.4.2/libIndexStore.xcframework.zip",
        sha256 = "e726f2b4dfe8efacfaf870cd628bd8f37d79c18e9890a012cb66c472d0e2bed9",
        build_file_content = """
load("@build_bazel_rules_apple//apple:apple.bzl", "apple_static_xcframework_import")

apple_static_xcframework_import(
    name = "libIndexStore",
    visibility = ["//visibility:public"],
    xcframework_imports = glob(["libIndexStore.xcframework/**"]),
)
        """,
    )

_EMPTY_LIBRARY = """\
load("@rules_cc//cc:defs.bzl", "cc_library")

cc_library(
    name = "libIndexStore",
    visibility = ["//visibility:public"],
)
"""

def _linux_shared_library_name(repository_ctx, library):
    # The ELF SONAME, rather than the symlink target's basename, is the name
    # requested by the runtime loader. These can differ (e.g. .so.1 vs .so.1.2).
    readelf = repository_ctx.which("readelf")
    if readelf == None:
        fail("readelf is required to locate libIndexStore's SONAME; install binutils")
    result = repository_ctx.execute([readelf, "--dynamic", str(library)], environment = {"LC_ALL": "C"})
    if result.return_code != 0:
        fail("Failed to read libIndexStore's SONAME: %s" % result.stderr)
    for line in result.stdout.splitlines():
        if "(SONAME)" in line:
            name = line.partition("[")[2].partition("]")[0]
            if not name or "/" in name or name in [".", ".."]:
                fail("Unsupported libIndexStore SONAME: %s" % line)
            return name

    # Without a SONAME, link using the original, unversioned filename.
    return library.basename

def _linux_indexstore_impl(repository_ctx):
    os_name = repository_ctx.os.name
    if "linux" not in os_name.lower():
        repository_ctx.file("BUILD.bazel", _EMPTY_LIBRARY)
        return
    swiftc = repository_ctx.which("swiftc")
    if swiftc == None:
        repository_ctx.file("BUILD.bazel", _EMPTY_LIBRARY)
        return
    lib_dir = repository_ctx.path(str(swiftc.realpath.dirname.dirname) + "/lib")
    indexstore = lib_dir.get_child("libIndexStore.so")
    if not indexstore.exists:
        fail("libIndexStore.so not found at %s" % indexstore)
    library_name = _linux_shared_library_name(repository_ctx, indexstore)
    repository_ctx.symlink(indexstore, library_name)
    repository_ctx.file("BUILD.bazel", """\
load("@rules_cc//cc:defs.bzl", "cc_import")

cc_import(
    name = "libIndexStore",
    shared_library = "{library_name}",
    visibility = ["//visibility:public"],
)
""".format(library_name = library_name))

_linux_indexstore = repository_rule(
    implementation = _linux_indexstore_impl,
)

def _bzlmod_deps(_):
    swift_index_store_dependencies(bzlmod = True)
    _linux_indexstore(name = "LinuxIndexStore")

bzlmod_deps = module_extension(implementation = _bzlmod_deps)
