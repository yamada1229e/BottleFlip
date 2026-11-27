import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../domain/models.dart';

class BottleThumbnail extends StatelessWidget {
  const BottleThumbnail(this.bottle, {super.key});
  final BottleProfile bottle;

  @override
  Widget build(BuildContext context) {
    final placeholder = Icon(
      bottle.favorite ? Icons.star_rounded : Icons.water_drop_outlined,
    );
    final photo = bottle.photo;
    return photo == null
        ? placeholder
        : ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.memory(
              base64Decode(photo),
              height: 39,
              width: 39,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => placeholder,
              excludeFromSemantics: true,
            ),
          );
  }
}
