package com.gleamslime.slime_works

import android.graphics.BitmapFactory
import android.os.Bundle
import android.view.WindowManager
import android.support.v4.media.MediaMetadataCompat
import android.support.v4.media.session.MediaSessionCompat
import android.support.v4.media.session.PlaybackStateCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    private var mediaSession: MediaSessionCompat? = null

    /// 当前媒体源与已解码封面：进度更新不再重复传图/解码，换源时丢弃旧封面。
    private var currentSource: String = ""
    private var currentArtwork: android.graphics.Bitmap? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // 初始化 MediaSession，供锁屏控件使用
        mediaSession = MediaSessionCompat(this, "SlimeWorksMediaSession").also { session ->
            session.setFlags(
                MediaSessionCompat.FLAG_HANDLES_MEDIA_BUTTONS or
                    MediaSessionCompat.FLAG_HANDLES_TRANSPORT_CONTROLS
            )
            session.setPlaybackState(
                PlaybackStateCompat.Builder()
                    .setActions(
                        PlaybackStateCompat.ACTION_PLAY or
                            PlaybackStateCompat.ACTION_PAUSE or
                            PlaybackStateCompat.ACTION_PLAY_PAUSE,
                    )
                    .setState(PlaybackStateCompat.STATE_PLAYING, 0, 1f)
                    .build(),
            )
            session.isActive = true
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "slime_works/media_session",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setNowPlaying" -> {
                    val args = call.arguments as? Map<*, *>
                    val title = args?.get("title") as? String ?: ""
                    val artist = args?.get("artist") as? String ?: ""
                    val source = args?.get("source") as? String ?: ""
                    val artworkBytes = args?.get("artwork") as? ByteArray

                    if (source != currentSource) {
                        currentSource = source
                        currentArtwork = null
                    }
                    if (artworkBytes != null) {
                        val bmp = BitmapFactory.decodeByteArray(artworkBytes, 0, artworkBytes.size)
                        if (bmp != null) {
                            currentArtwork = bmp
                        }
                    }

                    val metaBuilder =
                        MediaMetadataCompat.Builder()
                            .putString(MediaMetadataCompat.METADATA_KEY_TITLE, title)
                            .putString(MediaMetadataCompat.METADATA_KEY_ARTIST, artist)

                    currentArtwork?.let { bmp ->
                        metaBuilder.putBitmap(MediaMetadataCompat.METADATA_KEY_ALBUM_ART, bmp)
                    }
                    mediaSession?.setMetadata(metaBuilder.build())
                    result.success(null)
                }

                "setKeepScreenOn" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    if (enabled) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                    result.success(null)
                }

                "isPipSupported" -> {
                    // Android 8.0+ (API 26+) 支持 PiP
                    result.success(android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O)
                }

                "enterPip" -> {
                    if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
                        // 16:9：远程节点视频多是横屏素材，PiP 窗口别缩成窄条
                        val params = android.app.PictureInPictureParams.Builder()
                            .setAspectRatio(android.util.Rational(16, 9))
                            .build()
                        enterPictureInPictureMode(params)
                        result.success(null)
                    } else {
                        result.error("UNSUPPORTED", "该设备不支持画中画", null)
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        mediaSession?.release()
        super.onDestroy()
    }
}
