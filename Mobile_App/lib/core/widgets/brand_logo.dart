import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Company logo from the ERP (logo_url is relative to the ERP's API origin), with an initials fallback.
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, required this.apiBase, required this.logoUrl, required this.name, this.size = 40});
  final String apiBase;
  final String? logoUrl;
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(size / 4)),
      child: Text(
        name.isEmpty ? 'E' : name.trim()[0].toUpperCase(),
        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: size * 0.45),
      ),
    );
    final url = logoUrl;
    if (url == null || url.isEmpty) return fallback;
    final full = url.startsWith('http') ? url : '$apiBase${url.startsWith('/') ? '' : '/'}$url';
    return ClipRRect(
      borderRadius: BorderRadius.circular(size / 4),
      child: Image.network(full, width: size, height: size, fit: BoxFit.contain, errorBuilder: (_, __, ___) => fallback),
    );
  }
}
