#!/bin/bash
set -e

echo "1. Creando estructura del proyecto Android..."
mkdir -p app/src/main/java/com/radar/solana
mkdir -p .github/workflows

cat << 'INNER' > settings.gradle.kts
pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}
rootProject.name = "SolanaNewsRadar"
include(":app")
INNER

cat << 'INNER' > build.gradle.kts
plugins {
    id("com.android.application") version "8.3.2" apply false
    id("org.jetbrains.kotlin.android") version "1.9.23" apply false
}
INNER

cat << 'INNER' > gradle.properties
org.gradle.jvmargs=-Xmx2048m -Dfile.encoding=UTF-8
android.useAndroidX=true
kotlin.code.style=official
android.nonTransitiveRClass=true
INNER

cat << 'INNER' > app/build.gradle.kts
plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.radar.solana"
    compileSdk = 34

    defaultConfig {
        applicationId = "com.radar.solana"
        minSdk = 26
        targetSdk = 34
        versionCode = 1
        versionName = "1.0"
    }

    buildTypes {
        release {
            isMinifyEnabled = false
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
    buildFeatures {
        compose = true
    }
    composeOptions {
        kotlinCompilerExtensionVersion = "1.5.11"
    }
}

dependencies {
    implementation("androidx.core:core-ktx:1.13.1")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.8.0")
    implementation("androidx.activity:activity-compose:1.9.0")
    implementation(platform("androidx.compose:compose-bom:2024.05.00"))
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.material3:material3")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.0")
}
INNER

cat << 'INNER' > app/src/main/AndroidManifest.xml
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://android.com">

    <uses-permission android:name="android.permission.INTERNET" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_DATA_SYNC" />
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
    <uses-permission android:name="android.permission.VIBRATE" />

    <application
        android:allowBackup="true"
        android:label="Solana News Radar"
        android:theme="@android:style/Theme.Material.NoActionBar">

        <activity
            android:name=".MainActivity"
            android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>

        <service
            android:name=".RadarService"
            android:enabled="true"
            android:exported="false"
            android:foregroundServiceType="dataSync" />
    </application>
</manifest>
INNER

cat << 'INNER' > app/src/main/java/com/radar/solana/RadarService.kt
package com.radar.solana

import android.app.*
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import kotlinx.coroutines.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import org.xmlpull.v1.XmlPullParser
import org.xmlpull.v1.XmlPullParserFactory
import java.io.StringReader
import java.util.concurrent.TimeUnit

data class GemAlert(
    val name: String,
    val symbol: String,
    val ca: String,
    val mcap: Double,
    val liquidity: Double,
    val volume5m: Double,
    val securityInfo: String,
    var entryPrice: Double = 0.0,
    var peakPrice: Double = 0.0,
    var initialBuys5m: Int = 0,
    var isMonitoringExit: Boolean = true,
    var exitAlertSent: Boolean = false
)

class RadarService : Service() {

    private val serviceScope = CoroutineScope(Dispatchers.IO + SupervisorJob())
    private val client = OkHttpClient.Builder()
        .connectTimeout(8, TimeUnit.SECONDS)
        .readTimeout(8, TimeUnit.SECONDS)
        .build()

    private val alertados = mutableSetOf<String>()
    private var isRunning = false

    companion object {
        const val CHANNEL_SERVICE_ID = "radar_service_channel"
        const val CHANNEL_ALERTS_ID = "radar_gems_alerts"
        val detectedGems = mutableListOf<GemAlert>()
        var statusLog = "Radar detenido"
        var onUpdateUI: (() -> Unit)? = null

        fun triggerTestAlert(context: Context) {
            val testGem = GemAlert(
                name = "Test Viral Coin",
                symbol = "TEST",
                ca = "So11111111111111111111111111111111111111112",
                mcap = 45000.0,
                liquidity = 18500.0,
                volume5m = 22400.0,
                securityInfo = "Creador: 2.1% | Top10: 14.5%",
                entryPrice = 0.001,
                peakPrice = 0.0015,
                initialBuys5m = 120
            )
            detectedGems.add(0, testGem)
            onUpdateUI?.invoke()

            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val notification = NotificationCompat.Builder(context, CHANNEL_ALERTS_ID)
                .setContentTitle("🚨 PRUEBA: ${testGem.name} ($${testGem.symbol})")
                .setContentText("MCap: $45,000 | Vol 5m: $22,400 | ${testGem.securityInfo}")
                .setSmallIcon(android.R.drawable.ic_dialog_alert)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setDefaults(Notification.DEFAULT_ALL)
                .build()

            manager.notify(9999, notification)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        createNotificationChannels()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == "STOP") {
            stopSelf()
            return START_NOT_STICKY
        }

        if (!isRunning) {
            isRunning = true
            startForeground(1, buildServiceNotification("Iniciando escaneo en Solana..."))
            startDiscoveryLoop()
            startEarlyDumpMonitorLoop()
        }
        return START_STICKY
    }

    private fun startDiscoveryLoop() {
        serviceScope.launch {
            while (isActive && isRunning) {
                try {
                    updateStatus("Leyendo noticias virales...")
                    val keywords = fetchNewsKeywords()
                    for (kw in keywords) {
                        if (!isRunning) break
                        updateStatus("Buscando tendencia: '$kw'")
                        scanDexScreener(kw)
                        delay(1500)
                    }
                    updateStatus("Vigilando mercado... (Ciclo completo)")
                } catch (e: Exception) {
                    updateStatus("Reintentando conexión...")
                }
                delay(20000)
            }
        }
    }

    private fun startEarlyDumpMonitorLoop() {
        serviceScope.launch {
            while (isActive && isRunning) {
                try {
                    monitorActiveGemsForEarlyDump()
                } catch (e: Exception) { }
                delay(8000)
            }
        }
    }

    private fun monitorActiveGemsForEarlyDump() {
        val activeTokens = detectedGems.filter { it.isMonitoringExit && !it.exitAlertSent }
        if (activeTokens.isEmpty()) return

        val addresses = activeTokens.take(30).joinToString(",") { it.ca }
        val req = Request.Builder()
            .url("https://dexscreener.com")
            .build()

        client.newCall(req).execute().use { resp ->
            val body = resp.body?.string() ?: return
            val pairs = JSONObject(body).optJSONArray("pairs") ?: return

            for (i in 0 until pairs.length()) {
                val p = pairs.getJSONObject(i)
                if (p.optString("chainId") != "solana") continue

                val ca = p.getJSONObject("baseToken").getString("address")
                val gem = activeTokens.find { it.ca == ca } ?: continue

                val currentPrice = p.optString("priceUsd", "0").toDoubleOrNull() ?: 0.0
                if (currentPrice <= 0.0) continue

                if (gem.entryPrice == 0.0) gem.entryPrice = currentPrice
                if (currentPrice > gem.peakPrice) gem.peakPrice = currentPrice

                val dropFromPeakPct = ((gem.peakPrice - currentPrice) / gem.peakPrice) * 100.0
                val txnsM5 = p.optJSONObject("txns")?.optJSONObject("m5")
                val buys5m = txnsM5?.optInt("buys", 0) ?: 0
                val sells5m = txnsM5?.optInt("sells", 0) ?: 0
                val currentVol5m = p.optJSONObject("volume")?.optDouble("m5", 0.0) ?: 0.0

                var alertaPreventiva: String? = null

                if (sells5m >= 12 && sells5m > (buys5m * 1.4)) {
                    alertaPreventiva = "⚠️ DISTRIBUCIÓN: $sells5m ventas vs $buys5m compras (5m). Ballenas saliendo."
                } else if (gem.initialBuys5m > 20 && buys5m < (gem.initialBuys5m * 0.4) && sells5m >= buys5m) {
4.dp)
) { Text("Gráfico", color = Color.White, fontSize = 11.sp) }

Button(
onClick = { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("jup.ag{gem.ca}"))) },
colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF8957E5)),
modifier = Modifier.weight(1f),
contentPadding = PaddingValues(horizontal = 4.dp)
) { Text("Comprar", color = Color.White, fontSize = 11.sp) }

Button(
onClick = { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("jup.ag{gem.ca}-SOL"))) },
colors = ButtonDefaults.buttonColors(containerColor = Color(0xFFDA3633)),
modifier = Modifier.weight(1f),
contentPadding = PaddingValues(horizontal = 4.dp)
) { Text("Vender", color = Color.White, fontSize = 11.sp) }
}
}
}
}
INNER

cat << 'INNER' > .github/workflows/build_apk.yml
name: Compilar APK Android
on:
push:
branches: [ "main" ]
workflow_dispatch:

jobs:
build:
runs-on: ubuntu-latest
steps:
- uses: actions/checkout@v4
- uses: actions/setup-java@v4
with:
java-version: '17'
distribution: 'temurin'
- name: Instalar Gradle y compilar APK
uses: gradle/actions/setup-gradle@v3
with:
gradle-version: '8.4'
- name: Generar APK Debug
run: gradle assembleDebug
- name: Subir APK listo
uses: actions/upload-artifact@v4
with:
name: SolanaNewsRadar-APK
path: app/build/outputs/apk/debug/app-debug.apk
INNER

echo "2. Subiendo proyecto a GitHub..."
git add .
git commit -m "Crear app nativa Solana News Radar con detector de sobreventa"
git push origin main
echo "✅ ¡LISTO! Ve a la pestaña 'Actions' de tu repositorio en GitHub para descargar tu APK en 3 minutos."
