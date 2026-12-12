package com.eyzflow.player.manager

import android.os.Handler
import android.os.Looper
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.TransferListener
import androidx.media3.exoplayer.upstream.BandwidthMeter
import androidx.media3.exoplayer.upstream.DefaultBandwidthMeter
import java.util.concurrent.atomic.AtomicLong

/**
 * ExoPlayer's bandwidth meter with a starting bitrate per load (EYF-1003):
 * after [arm], [getBitrateEstimate] answers `startBitrate` until the media
 * loaded since then is enough for a measured estimate (2 s of transfers or
 * 512 KB, the thresholds [DefaultBandwidthMeter] uses before it trusts its
 * own samples). The first track selection therefore starts at that bitrate
 * instead of ExoPlayer's guess for the network type, and adaptive playback
 * takes over once the first segments are measured.
 *
 * Unarmed it is [delegate], exactly. It listens to [delegate]'s samples
 * only while armed, so a released player leaves no listener behind once the
 * shared meter has measured again. Called on the main thread.
 */
@UnstableApi
class StartBitrateBandwidthMeter(
    private val delegate: DefaultBandwidthMeter
) : BandwidthMeter, BandwidthMeter.EventListener {

    /** The starting bitrate while armed; 0 when not. */
    private val startBitrate = AtomicLong(0)
    private val sampledMs = AtomicLong(0)
    private val sampledBytes = AtomicLong(0)

    private var listening = false

    /** Starts the next load at [bitrate] (bits per second); null or <= 0: ExoPlayer's own start. */
    fun arm(bitrate: Long?) {
        sampledMs.set(0)
        sampledBytes.set(0)
        if (bitrate != null && bitrate > 0) {
            startBitrate.set(bitrate)
            if (!listening) {
                delegate.addEventListener(Handler(Looper.getMainLooper()), this)
                listening = true
            }
        } else {
            disarm()
        }
    }

    private fun disarm() {
        startBitrate.set(0)
        if (listening) {
            delegate.removeEventListener(this)
            listening = false
        }
    }

    override fun getBitrateEstimate(): Long {
        val start = startBitrate.get()
        return if (start > 0) start else delegate.bitrateEstimate
    }

    override fun getTimeToFirstByteEstimateUs(): Long = delegate.timeToFirstByteEstimateUs

    override fun getTransferListener(): TransferListener? = delegate.transferListener

    override fun addEventListener(eventHandler: Handler, eventListener: BandwidthMeter.EventListener) {
        delegate.addEventListener(eventHandler, eventListener)
    }

    override fun removeEventListener(eventListener: BandwidthMeter.EventListener) {
        delegate.removeEventListener(eventListener)
    }

    override fun onBandwidthSample(elapsedMs: Int, bytesTransferred: Long, bitrateEstimate: Long) {
        if (startBitrate.get() == 0L) return
        val ms = sampledMs.addAndGet(elapsedMs.toLong())
        val bytes = sampledBytes.addAndGet(bytesTransferred)
        if (ms >= ELAPSED_MILLIS_FOR_ESTIMATE || bytes >= BYTES_TRANSFERRED_FOR_ESTIMATE) {
            disarm()
        }
    }

    private companion object {
        const val ELAPSED_MILLIS_FOR_ESTIMATE = 2_000L
        const val BYTES_TRANSFERRED_FOR_ESTIMATE = 512L * 1024
    }
}
