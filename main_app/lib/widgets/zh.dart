import 'dart:ui' show LocaleStringAttribute;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show AttributedString;

/// 繁體中文語言標記（v15 新增）。
///
/// 為什麼需要：TalkBack 唸 App 的文字時，如果文字沒有標明是什麼語言，
/// 就會用手機「文字轉語音」的預設語言唸；預設語言不是中文時，中文會被跳過、
/// 只剩數字和英文被唸出來（電話、Email 用英文唸就是這個現象）。
/// 標明 zh-TW 之後，TalkBack 會自己切到中文語音。
const zhTW = Locale('zh', 'TW');

/// 給 Semantics(attributedLabel / attributedHint) 用的「帶語言標記的文字」
AttributedString zhLabel(String s) => AttributedString(
      s,
      attributes: [
        LocaleStringAttribute(
          range: TextRange(start: 0, end: s.length),
          locale: zhTW,
        ),
      ],
    );

/// 取代 Text：畫面看起來一樣，但螢幕報讀器會知道這段是繁體中文。
class ZhText extends StatelessWidget {
  final String data;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;

  const ZhText(
    this.data, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
  });

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(text: data, locale: zhTW),
      style: style,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
    );
  }
}
