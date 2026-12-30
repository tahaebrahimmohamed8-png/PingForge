cat << 'EOF' > setup_lagofast_lite.sh
#!/usr/bin/env bash
set -e

ROOT="lagofast-lite-android"
mkdir -p "$ROOT/app/src/main/java/com/lagofastlite/network"
mkdir -p "$ROOT/app/src/main/java/com/lagofastlite/vpn"
mkdir -p "$ROOT/app/src/main/java/com/lagofastlite/ui"
mkdir -p "$ROOT/.github/workflows"

cat << 'FILE' > "$ROOT/settings.gradle.kts"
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
rootProject.name = "LagoFastLite"
include(":app")
FILE

cat << 'FILE' > "$ROOT/build.gradle.kts"
plugins {
    id("com.android.application") version "8.7.2" apply false
    id("org.jetbrains.kotlin.android") version "1.9.25" apply false
}
FILE

cat << 'FILE' > "$ROOT/app/build.gradle.kts"
plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.lagofastlite"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.lagofastlite"
        minSdk = 26
        targetSdk = 35
        versionCode = 1
        versionName = "1.0.0"
    }

    buildFeatures {
        compose = true
    }
    composeOptions {
        kotlinCompilerExtensionVersion = "1.5.15"
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
}

dependencies {
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation(platform("androidx.compose:compose-bom:2024.12.01"))
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.material3:material3")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
}
FILE

cat << 'FILE' > "$ROOT/app/src/main/AndroidManifest.xml"
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">

    <uses-permission android:name="android.permission.INTERNET" />
    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE" />

    <queries>
        <package android:name="com.tencent.ig" />
        <package android:name="com.pubg.imobile" />
        <package android:name="com.ea.gp.fifamobile" />
        <package android:name="jp.konami.pesam" />
    </queries>

    <application
        android:allowBackup="true"
        android:label="LagoFast Lite"
        android:theme="@android:style/Theme.Material.Light.NoActionBar">

        <service
            android:name=".vpn.DnsBoostVpnService"
            android:permission="android.permission.BIND_VPN_SERVICE"
            android:exported="false">
            <intent-filter>
                <action android:name="android.net.VpnService" />
            </intent-filter>
        </service>

        <activity
            android:name=".MainActivity"
            android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>
    </application>
</manifest>
FILE

cat << 'FILE' > "$ROOT/app/src/main/java/com/lagofastlite/network/PingService.kt"
package com.lagofastlite.network

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.net.InetSocketAddress
import java.net.Socket

data class RegionPing(
    val region: String,
    val host: String,
    val latencyMs: Long?,
    val lossPercent: Int
)

object PingService {
    private val targets = listOf(
        "Middle East (Cloudflare Edge)" to "1.1.1.1",
        "Europe Route (Quad9)" to "9.9.9.9",
        "Global DNS Route" to "8.8.8.8"
    )

    suspend fun measureAll(samples: Int = 4): List<RegionPing> = withContext(Dispatchers.IO) {
        targets.map { (name, host) ->
            val readings = mutableListOf<Long>()
            var failed = 0

            repeat(samples) {
                val start = System.nanoTime()
                val ok = try {
                    Socket().use { socket ->
                        socket.soTimeout = 1500
                        socket.connect(InetSocketAddress(host, 53), 1500)
                    }
                    true
                } catch (_: Exception) {
                    false
                }

                if (ok) {
                    readings.add((System.nanoTime() - start) / 1_000_000)
                } else {
                    failed++
                }
            }

            val avg = if (readings.isNotEmpty()) readings.average().toLong() else null
            val loss = (failed * 100) / samples
            RegionPing(name, host, avg, loss)
        }
    }
}
FILE

cat << 'FILE' > "$ROOT/app/src/main/java/com/lagofastlite/vpn/DnsBoostVpnService.kt"
package com.lagofastlite.vpn

import android.content.Intent
import android.net.VpnService
import android.os.ParcelFileDescriptor
import java.util.concurrent.atomic.AtomicBoolean

class DnsBoostVpnService : VpnService() {

    private var vpnInterface: ParcelFileDescriptor? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopTunnel()
                stopSelf()
                return START_NOT_STICKY
            }
            else -> {
                val primaryDns = intent?.getStringExtra(EXTRA_DNS) ?: "1.1.1.1"
                startTunnel(primaryDns)
            }
        }
        return START_STICKY
    }

    private fun startTunnel(dns: String) {
        if (vpnInterface != null) return

        val builder = Builder()
            .setSession("LagoFastLite Boost")
            .addAddress("10.20.30.1", 32)
            .addDnsServer(dns)
            .addDnsServer("8.8.8.8")
            .setMtu(1400)

        try {
            builder.addDisallowedApplication(packageName)
        } catch (_: Exception) { }

        vpnInterface = builder.establish()
        isRunning.set(vpnInterface != null)
    }

    private fun stopTunnel() {
        try {
            vpnInterface?.close()
        } catch (_: Exception) { }
        vpnInterface = null
        isRunning.set(false)
    }

    override fun onDestroy() {
        stopTunnel()
        super.onDestroy()
    }

    companion object {
        const val ACTION_START = "com.lagofastlite.START"
        const val ACTION_STOP = "com.lagofastlite.STOP"
        const val EXTRA_DNS = "extra_dns"
        val isRunning = AtomicBoolean(false)
    }
}
FILE

cat << 'FILE' > "$ROOT/app/src/main/java/com/lagofastlite/ui/BoosterScreen.kt"
package com.lagofastlite.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.lagofastlite.network.RegionPing

data class GameTarget(val name: String, val packageName: String, val installed: Boolean)

@Composable
fun BoosterScreen(
    isBoosting: Boolean,
    selectedDns: String,
    pings: List<RegionPing>,
    games: List<GameTarget>,
    isTesting: Boolean,
    onSelectDns: (String) -> Unit,
    onToggleBoost: () -> Unit,
    onTestPing: () -> Unit,
    onLaunchGame: (String) -> Unit
) {
    val dnsOptions = listOf("1.1.1.1", "8.8.8.8", "9.9.9.9")

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text("LagoFast Lite — Game Route Booster", style = MaterialTheme.typography.headlineSmall)
        Text(
            if (isBoosting) "الحالة: نشط (DNS Tunnel: $selectedDns)" else "الحالة: متوقف",
            style = MaterialTheme.typography.bodyMedium
        )

        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            dnsOptions.forEach { dns ->
                FilterChip(
                    selected = selectedDns == dns,
                    onClick = { onSelectDns(dns) },
                    label = { Text(dns) }
                )
            }
        }

        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Button(onClick = onToggleBoost, modifier = Modifier.weight(1f)) {
                Text(if (isBoosting) "إيقاف التحسين" else "تشغيل التحسين")
            }
            OutlinedButton(onClick = onTestPing, enabled = !isTesting) {
                Text(if (isTesting) "جاري الفحص..." else "فحص البينج")
            }
        }

        Text("المسارات والبينج", style = MaterialTheme.typography.titleMedium)
        LazyColumn(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            items(pings) { item ->
                Card(modifier = Modifier.fillMaxWidth()) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(12.dp),
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Column {
                            Text(item.region, style = MaterialTheme.typography.titleSmall)
                            Text("Loss: ${item.lossPercent}%", style = MaterialTheme.typography.bodySmall)
                        }
                        Text(item.latencyMs?.let { "$it ms" } ?: "Timeout")
                    }
                }
            }

            item {
                Spacer(modifier = Modifier.height(6.dp))
                Text("الألعاب", style = MaterialTheme.typography.titleMedium)
            }

            items(games) { game ->
                Card(modifier = Modifier.fillMaxWidth()) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(12.dp),
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Text(game.name, style = MaterialTheme.typography.titleSmall)
                        Button(
                            enabled = game.installed,
                            onClick = { onLaunchGame(game.packageName) }
                        ) {
                            Text(if (game.installed) "تشغيل" else "غير مثبت")
                        }
                    }
                }
            }
        }
    }
}
FILE

cat << 'FILE' > "$ROOT/app/src/main/java/com/lagofastlite/MainActivity.kt"
package com.lagofastlite

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.VpnService
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.*
import androidx.lifecycle.lifecycleScope
import com.lagofastlite.network.PingService
import com.lagofastlite.network.RegionPing
import com.lagofastlite.ui.BoosterScreen
import com.lagofastlite.ui.GameTarget
import com.lagofastlite.vpn.DnsBoostVpnService
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {

    private var selectedDnsState = "1.1.1.1"
    private var onBoostStateChanged: ((Boolean) -> Unit)? = null

    private val vpnPermissionLauncher =
        registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
            if (result.resultCode == Activity.RESULT_OK) {
                startBoostService(selectedDnsState)
                onBoostStateChanged?.invoke(true)
            }
        }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val trackedGames = listOf(
            "PUBG Mobile" to "com.tencent.ig",
            "BGMI" to "com.pubg.imobile",
            "EA SPORTS FC Mobile" to "com.ea.gp.fifamobile",
            "eFootball" to "jp.konami.pesam"
        ).map { (name, pkg) ->
            GameTarget(name, pkg, isPackageInstalled(pkg))
        }

        setContent {
            var isBoosting by remember { mutableStateOf(DnsBoostVpnService.isRunning.get()) }
            var selectedDns by remember { mutableStateOf("1.1.1.1") }
            var pings by remember { mutableStateOf<List<RegionPing>>(emptyList()) }
            var isTesting by remember { mutableStateOf(false) }

            onBoostStateChanged = { isBoosting = it }

            fun runPing() {
                lifecycleScope.launch {
                    isTesting = true
                    pings = PingService.measureAll()
                    isTesting = false
                }
            }

            LaunchedEffect(Unit) { runPing() }

            BoosterScreen(
                isBoosting = isBoosting,
                selectedDns = selectedDns,
                pings = pings,
                games = trackedGames,
                isTesting = isTesting,
                onSelectDns = {
                    selectedDns = it
                    selectedDnsState = it
                    if (isBoosting) {
                        stopService(Intent(this, DnsBoostVpnService::class.java).apply {
                            action = DnsBoostVpnService.ACTION_STOP
                        })
                        startBoostService(it)
                    }
                },
                onToggleBoost = {
                    if (isBoosting) {
                        stopService(Intent(this, DnsBoostVpnService::class.java).apply {
                            action = DnsBoostVpnService.ACTION_STOP
                        })
                        isBoosting = false
                    } else {
                        val intent = VpnService.prepare(this)
                        if (intent != null) {
                            vpnPermissionLauncher.launch(intent)
                        } else {
                            startBoostService(selectedDns)
                            isBoosting = true
                        }
                    }
                },
                onTestPing = { runPing() },
                onLaunchGame = { pkg ->
                    packageManager.getLaunchIntentForPackage(pkg)?.let { startActivity(it) }
                }
            )
        }
    }

    private fun isPackageInstalled(pkg: String): Boolean = try {
        packageManager.getPackageInfo(pkg, 0)
        true
    } catch (_: PackageManager.NameNotFoundException) {
        false
    }

    private fun startBoostService(dns: String) {
        startService(Intent(this, DnsBoostVpnService::class.java).apply {
            action = DnsBoostVpnService.ACTION_START
            putExtra(DnsBoostVpnService.EXTRA_DNS, dns)
        })
    }
}
FILE

cat << 'FILE' > "$ROOT/.github/workflows/build-apk.yml"
name: Build Debug APK
on:
  push:
    branches: [ main ]
  workflow_dispatch:

jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: "17"
      - uses: gradle/actions/setup-gradle@v4
      - name: Assemble APK
        run: gradle assembleDebug
      - uses: actions/upload-artifact@v4
        with:
          name: lagofast-lite-debug-apk
          path: app/build/outputs/apk/debug/app-debug.apk
FILE

echo "Done! Project created in ./$ROOT"
EOF
chmod +x setup_lagofast_lite.sh && ./setup_lagofast_lite.sh
