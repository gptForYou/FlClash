import 'dart:io';

import 'package:fl_clash/common/release_asset.dart';
import 'package:path/path.dart' as p;

import 'context.dart';
import 'steps.dart';

/// Where `flutter build ios --release` writes the app bundle it built.
const iosAppPath = 'build/ios/iphoneos/Runner.app';

/// The bundle name the Runner target builds, and the folder an .ipa holds it in.
const iosBundleName = 'Runner.app';
const ipaPayloadDirectory = 'Payload';

/// The device build only: `flutter build ios` without a destination is arm64.
String iosSlice(ReleaseArch arch) {
  return arch == ReleaseArch.arm64 ? 'arm64' : 'x86_64';
}

/// The deployment target of `ios/Runner.xcodeproj`; build hooks inherit it, so
/// their C code declares the same minimum as the app.
const iosDeploymentTarget = '13.0';

/// FLUTTER_XCODE_* reaches xcodebuild's command line, so a stale global
/// `flutter config` cannot build another slice into this one's output.
Map<String, String> iosBuildEnvironment(ReleaseArch arch) => {
  'FLUTTER_XCODE_ARCHS': iosSlice(arch),
  'IPHONEOS_DEPLOYMENT_TARGET': iosDeploymentTarget,
};

/// Flutter answers a machine without a full Xcode with "Application not
/// configured for iOS", which points at the project rather than the toolchain.
Task verifyXcode() {
  return Task(
    'check that a full Xcode, not just the tools, is installed',
    () async {
      final selected = await Process.run('xcode-select', ['-p']);
      final path = (selected.stdout as String).trim();
      if (selected.exitCode != 0 || !path.contains('.app/Contents/Developer')) {
        throw PackageError(
          'xcode-select points at "$path"; an iOS build needs a full Xcode '
          'install. Install it from the App Store, then run '
          '`sudo xcode-select -s /Applications/Xcode.app/Contents/Developer` '
          'and `sudo xcodebuild -runFirstLaunch`.',
        );
      }
      final version = await Process.run('xcodebuild', ['-version']);
      if (version.exitCode != 0) {
        throw PackageError(
          'xcodebuild does not run: ${(version.stderr as String).trim()}',
        );
      }
      final sdks = await Process.run('xcodebuild', ['-showsdks']);
      if (sdks.exitCode != 0 || !(sdks.stdout as String).contains('iphoneos')) {
        throw const PackageError(
          'xcodebuild lists no iphoneos SDK; run `sudo xcodebuild -runFirstLaunch` '
          'or reinstall Xcode',
        );
      }
    },
  );
}

/// An .ipa is a zip of `Payload/<app>`: packaging one needs no signing, and
/// the device installs it once a team re-signs it.
TargetPlan planIpa(PackageContext context) {
  final name = context.assetName(context.arch, 'ipa');
  final stage = context.stagingPath('ipa');
  final payload = p.join(stage, ipaPayloadDirectory);
  final output = context.outputPath(name);

  return TargetPlan(
    steps: [
      Task('zip $iosAppPath into $name as $ipaPayloadDirectory/', () async {
        await recreateDirectory(stage);
        // `cp -R source dest` copies source's contents into dest when dest is
        // absent; make Payload first so the archive holds Payload/Runner.app.
        await recreateDirectory(payload);
        await Command('cp', [
          '-RH',
          context.path(iosAppPath),
          payload,
        ]).run(verbose: false);
        final previous = File(output);
        if (previous.existsSync()) previous.deleteSync();
        await Command('zip', [
          '-qry',
          output,
          ipaPayloadDirectory,
        ], workingDirectory: stage).run(verbose: false);
      }),
    ],
    artifacts: [PlannedArtifact(name: name, arch: context.arch)],
  );
}
