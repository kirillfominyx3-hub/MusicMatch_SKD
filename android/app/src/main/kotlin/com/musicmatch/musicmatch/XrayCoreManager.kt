package com.musicmatch.musicmatch

import android.content.Context
import android.net.Uri
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject

object XrayCoreManager {
    @Volatile
    var isRunning: Boolean = false
        private set

    private var coreController: Any? = null

    fun start(context: Context, link: String, socksPort: Int, httpPort: Int): String? {
        stop()
        val configJson = buildConfigJson(link, socksPort, httpPort)
            ?: return "Не удалось распарсить ссылку (поддерживаются vless:// и ss://)"

        return try {
            val libCls = Class.forName("libv2ray.Libv2ray")
            try {
                val initMethod = libCls.getMethod("initCoreEnv", String::class.java, String::class.java)
                initMethod.invoke(null, context.filesDir.absolutePath, "")
            } catch (_: NoSuchMethodException) {}

            val newCoreMethod = libCls.methods.firstOrNull {
                it.name == "newCoreController" && it.parameterCount == 1
            } ?: return "В libv2ray.aar не найден newCoreController"

            val handlerCls = newCoreMethod.parameterTypes[0]
            val handler = java.lang.reflect.Proxy.newProxyInstance(
                handlerCls.classLoader,
                arrayOf(handlerCls)
            ) { _, method, _ ->
                when (method.name) {
                    "onEmitStatus" -> 0L
                    "startup" -> 0L
                    "shutdown" -> 0L
                    else -> null
                }
            }

            val controller = newCoreMethod.invoke(null, handler)
                ?: return "Не удалось создать CoreController"
            val startLoop = controller.javaClass.getMethod("startLoop", String::class.java, Int::class.javaPrimitiveType)
            startLoop.invoke(controller, configJson, 0)

            coreController = controller
            isRunning = true
            null
        } catch (_: ClassNotFoundException) {
            "Не найден libv2ray.aar в android/app/libs"
        } catch (e: Exception) {
            "Ошибка запуска ядра: ${e.cause?.message ?: e.message}"
        }
    }

    fun stop() {
        try {
            coreController?.let { ctrl ->
                val stopLoop = ctrl.javaClass.getMethod("stopLoop")
                stopLoop.invoke(ctrl)
            }
        } catch (_: Exception) {
        } finally {
            coreController = null
            isRunning = false
        }
    }

    fun buildConfigJson(link: String, socksPort: Int, httpPort: Int): String? {
        val trimmed = link.trim()
        val outbound = when {
            trimmed.startsWith("vless://", ignoreCase = true) -> parseVless(trimmed)
            trimmed.startsWith("ss://", ignoreCase = true) -> parseShadowsocks(trimmed)
            else -> null
        } ?: return null

        val inbounds = JSONArray()
            .put(
                JSONObject()
                    .put("tag", "socks-in")
                    .put("listen", "127.0.0.1")
                    .put("port", socksPort)
                    .put("protocol", "socks")
                    .put("settings", JSONObject().put("auth", "noauth").put("udp", true))
            )
            .put(
                JSONObject()
                    .put("tag", "http-in")
                    .put("listen", "127.0.0.1")
                    .put("port", httpPort)
                    .put("protocol", "http")
            )

        val root = JSONObject()
            .put("log", JSONObject().put("loglevel", "warning"))
            .put("inbounds", inbounds)
            .put("outbounds", JSONArray().put(outbound))
        return root.toString()
    }

    private fun parseVless(link: String): JSONObject? {
        val uri = Uri.parse(link)
        val uuid = uri.userInfo ?: return null
        val host = uri.host ?: return null
        val port = if (uri.port > 0) uri.port else 443
        val q = { k: String -> uri.getQueryParameter(k)?.trim() ?: "" }

        val settings = JSONObject()
            .put("address", host)
            .put("port", port)
            .put("id", uuid)
            .put("encryption", q("encryption").ifEmpty { "none" })
        val flow = q("flow")
        if (flow.isNotEmpty()) settings.put("flow", flow)

        val network = q("type").ifEmpty { "tcp" }
        val security = q("security").ifEmpty { "none" }
        val stream = JSONObject()
            .put("network", network)
            .put("security", security)

        if (security == "tls") {
            val tls = JSONObject()
            tls.put("serverName", q("sni").ifEmpty { host })
            val fp = q("fp")
            if (fp.isNotEmpty()) tls.put("fingerprint", fp)
            val alpn = q("alpn")
            if (alpn.isNotEmpty()) tls.put("alpn", JSONArray(alpn.split(",")))
            stream.put("tlsSettings", tls)
        } else if (security == "reality") {
            val reality = JSONObject()
                .put("serverName", q("sni").ifEmpty { host })
                .put("fingerprint", q("fp").ifEmpty { "chrome" })
                .put("publicKey", q("pbk"))
                .put("shortId", q("sid"))
            val spx = q("spx")
            if (spx.isNotEmpty()) reality.put("spiderX", spx)
            stream.put("realitySettings", reality)
        }

        if (network == "ws") {
            val ws = JSONObject()
            val path = q("path")
            if (path.isNotEmpty()) ws.put("path", path)
            val hostHdr = q("host")
            if (hostHdr.isNotEmpty()) ws.put("headers", JSONObject().put("Host", hostHdr))
            stream.put("wsSettings", ws)
        } else if (network == "grpc") {
            val grpc = JSONObject()
            val sn = q("serviceName")
            if (sn.isNotEmpty()) grpc.put("serviceName", sn)
            stream.put("grpcSettings", grpc)
        } else if (network == "xhttp" || network == "splithttp") {
            val xhttp = JSONObject()
            val path = q("path")
            if (path.isNotEmpty()) xhttp.put("path", path)
            val hostHdr = q("host")
            if (hostHdr.isNotEmpty()) xhttp.put("host", hostHdr)
            val mode = q("mode")
            if (mode.isNotEmpty()) xhttp.put("mode", mode)
            val extraRaw = q("extra")
            if (extraRaw.isNotEmpty()) {
                try {
                    xhttp.put("extra", JSONObject(extraRaw))
                } catch (_: Exception) {}
            }
            stream.put("xhttpSettings", xhttp)
        }

        return JSONObject()
            .put("tag", "proxy")
            .put("protocol", "vless")
            .put("settings", settings)
            .put("streamSettings", stream)
    }

    private fun parseShadowsocks(link: String): JSONObject? {
        val raw = link.removePrefix("ss://").substringBefore("#")
        val decoded = if (raw.contains("@")) {
            val credsB64 = raw.substringBefore("@")
            val hostPort = raw.substringAfter("@").substringBefore("?")
            val creds = String(Base64.decode(credsB64, Base64.URL_SAFE or Base64.NO_PADDING or Base64.NO_WRAP))
            "$creds@$hostPort"
        } else {
            String(Base64.decode(raw, Base64.URL_SAFE or Base64.NO_PADDING or Base64.NO_WRAP))
        }
        val methodPass = decoded.substringBeforeLast("@")
        val hostPort = decoded.substringAfterLast("@")
        val method = methodPass.substringBefore(":")
        val password = methodPass.substringAfter(":")
        val host = hostPort.substringBefore(":")
        val port = hostPort.substringAfter(":").toIntOrNull() ?: return null

        return JSONObject()
            .put("tag", "proxy")
            .put("protocol", "shadowsocks")
            .put(
                "settings", JSONObject().put(
                    "servers", JSONArray().put(
                        JSONObject()
                            .put("address", host)
                            .put("port", port)
                            .put("method", method)
                            .put("password", password)
                    )
                )
            )
    }
}