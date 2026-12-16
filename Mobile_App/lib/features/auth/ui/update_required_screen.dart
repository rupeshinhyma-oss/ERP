import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/config/app_config.dart';
import '../../../core/widgets/common.dart';

class UpdateRequiredScreen extends StatelessWidget {
  const UpdateRequiredScreen({super.key});

  static String get storeUrl => Platform.isIOS ? AppConfig.appStoreUrl : AppConfig.playStoreUrl;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: EmptyState(
          icon: Icons.system_update_outlined,
          title: 'Update required',
          message: 'This version of the app is no longer supported.\nPlease install the latest version to continue.',
          action: storeUrl.isEmpty
              ? null
              : FilledButton.icon(
                  icon: const Icon(Icons.download),
                  label: const Text('Update now'),
                  onPressed: () => launchUrl(Uri.parse(storeUrl), mode: LaunchMode.externalApplication),
                ),
        ),
      );
}
