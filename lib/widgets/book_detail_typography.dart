import 'package:flutter/material.dart';

class BookDetailTypography {
  // 书名/作者跟随系统字体：内置思源宋体只有 3678 字、缺大量繁体字形，
  // 硬编码会让同一书名里的简体字用宋体、繁体字回退黑体，出现混排。
  static TextStyle title(BuildContext context) => TextStyle(
        fontSize: 24,
        fontWeight: FontWeight.bold,
        color: Theme.of(context).textTheme.bodyLarge!.color,
      );

  static TextStyle author(BuildContext context) => TextStyle(
        fontSize: 15,
        color: Theme.of(context).textTheme.bodyLarge!.color,
      );
}
