import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';

import 'package:flutter/material.dart';
import '../gifts/gift_artwork.dart';
import '../emoji_catalog.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:video_player/video_player.dart';
import 'package:lottie/lottie.dart';
import 'package:record/record.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:path_provider/path_provider.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

part 'modules/api.dart';
part 'modules/profile_avatar.dart';
part 'modules/auth_entry.dart';
part 'modules/auth_form.dart';
part 'modules/dashboard.dart';
part 'modules/creator_marketplace.dart';
part 'modules/chat_page.dart';
part 'modules/collectible_detail.dart';
part 'modules/stories_moderation_media.dart';

const _onlineViolet = Color(0xFF8B6CFF);
const _onlinePanel = Color(0xFFFFFFFF);
const _onlineMuted = Color(0xFF667085);
