import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:video_player/video_player.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'online/online_hub_page.dart' show OnlineHubPage, OnlineChatPage, PlyrgramApi, ProfileAvatar;
import 'gifts/gift_artwork.dart';
import 'push_notifications.dart';
import 'emoji_catalog.dart';

part 'features/app_shell.dart';
part 'features/stories.dart';
part 'features/contacts.dart';
part 'features/settings.dart';
part 'features/gift_models.dart';
part 'features/gift_store.dart';
part 'features/gift_widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await PushNotifications.initialize();
  await PlyrGramDemoWallet.restore();
  PlyrgramApi.sessionActive.addListener(PushNotifications.onSessionChanged);
  runApp(const PlyrGramApp());
}

const Color ink = Color(0xFFF4F6FA);
const Color panel = Color(0xFFFFFFFF);
const Color violet = Color(0xFF7655E8);
const Color muted = Color(0xFF667085);
const List<String> plyrgramAvatarAssets = [
  'assets/plyrgram/avatars/avatar_01.png',
  'assets/plyrgram/avatars/avatar_02.png',
  'assets/plyrgram/avatars/avatar_03.png',
  'assets/plyrgram/avatars/avatar_04.png',
  'assets/plyrgram/avatars/avatar_05.png',
  'assets/plyrgram/avatars/avatar_06.png',
  'assets/plyrgram/avatars/avatar_07.png',
  'assets/plyrgram/avatars/avatar_08.png',
  'assets/plyrgram/avatars/avatar_09.png',
  'assets/plyrgram/avatars/avatar_10.png',
  'assets/plyrgram/avatars/avatar_11.png',
  'assets/plyrgram/avatars/avatar_12.png',
  'assets/plyrgram/avatars/avatar_13.png',
  'assets/plyrgram/avatars/avatar_14.png',
  'assets/plyrgram/avatars/avatar_15.png',
  'assets/plyrgram/avatars/avatar_16.png',
  'assets/plyrgram/avatars/avatar_17.png',
  'assets/plyrgram/avatars/avatar_18.png',
  'assets/plyrgram/avatars/avatar_19.png',
  'assets/plyrgram/avatars/avatar_20.png',
];
