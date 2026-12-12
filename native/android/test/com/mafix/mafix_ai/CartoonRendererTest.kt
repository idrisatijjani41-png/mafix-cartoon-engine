package com.mafix.mafix_ai

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CartoonRendererTest {
    @Test
    fun frameCountRoundsUpToCoverPartialFinalFrame() {
        assertEquals(25, RenderDurationPolicy.frameCount(1.001))
        assertEquals(24, RenderDurationPolicy.frameCount(1.0))
    }

    @Test
    fun durationValidationAllowsOneFrameAndRejectsTruncation() {
        assertNull(
            RenderDurationPolicy.validate(
                hasAudio = true,
                hasVideo = true,
                sourceUs = 10_000_000.0,
                audioUs = 10_020_000.0,
                videoUs = 10_040_000.0,
                containerUs = 10_020_000.0
            )
        )
        assertTrue(
            RenderDurationPolicy.validate(
                hasAudio = true,
                hasVideo = true,
                sourceUs = 10_000_000.0,
                audioUs = 9_800_000.0,
                videoUs = 10_000_000.0,
                containerUs = 10_000_000.0
            )!!.contains("audio")
        )
        assertTrue(
            RenderDurationPolicy.validate(
                hasAudio = true,
                hasVideo = true,
                sourceUs = 10_000_000.0,
                audioUs = 10_000_000.0,
                videoUs = 9_900_000.0,
                containerUs = 10_000_000.0
            )!!.contains("video")
        )
        assertTrue(
            RenderDurationPolicy.validate(
                hasAudio = false,
                hasVideo = true,
                sourceUs = 10_000_000.0,
                audioUs = 10_000_000.0,
                videoUs = 10_000_000.0,
                containerUs = 10_000_000.0
            )!!.contains("audio track")
        )
    }

    @Test
    fun sourceDurationValidationDoesNotUseLastSpeechTimestamp() {
        val sourceWithTrailingSilenceUs = 12_000_000.0
        assertNull(
            RenderDurationPolicy.validate(
                hasAudio = true,
                hasVideo = true,
                sourceUs = sourceWithTrailingSilenceUs,
                audioUs = sourceWithTrailingSilenceUs,
                videoUs = sourceWithTrailingSilenceUs,
                containerUs = sourceWithTrailingSilenceUs
            )
        )
    }

    @Test
    fun localFaceLandmarksResolveNormalizedMouthPosition() {
        val mouth = MouthPositionResolver.fromEyeLandmarks(
            eyeCenterX = 128.0,
            eyeCenterY = 80.0,
            eyeDistance = 40.0,
            imageWidth = 256,
            imageHeight = 256
        )
        assertNotNull(mouth)
        assertEquals(0.5f, mouth!!.centerX, 0.001f)
        assertEquals(0.453125f, mouth.centerY, 0.001f)
        assertEquals(0.140625f, mouth.width, 0.001f)
        assertEquals(0.05f, mouth.height, 0.001f)
    }

    @Test
    fun invalidMouthMetadataIsRejectedInsteadOfGuessed() {
        assertNull(
            MouthPositionResolver.fromMetadata(
                mapOf(
                    "center_x" to 0.5,
                    "center_y" to 0.5,
                    "width" to 0.9,
                    "height" to 0.05
                )
            )
        )
        assertNull(
            MouthPositionResolver.fromEyeLandmarks(
                eyeCenterX = Double.NaN,
                eyeCenterY = 80.0,
                eyeDistance = 40.0,
                imageWidth = 256,
                imageHeight = 256
            )
        )
    }

    @Test
    fun mouthCurveSelectionIsTimestampedAndSpeakerIsolated() {
        val character = mapOf(
            "mouthCurve" to listOf(
                mapOf("t" to 1.0, "state" to "closed"),
                mapOf("t" to 1.2, "state" to "open"),
                mapOf("t" to 1.4, "state" to "wide"),
                mapOf("t" to 1.6, "state" to "neutral")
            )
        )
        assertEquals(
            MouthShape.CLOSED,
            MouthStateSelector.select(character, 1.1, true)
        )
        assertEquals(
            MouthShape.OPEN,
            MouthStateSelector.select(character, 1.3, true)
        )
        assertEquals(
            MouthShape.WIDE,
            MouthStateSelector.select(character, 1.5, true)
        )
        assertEquals(
            MouthShape.CLOSED,
            MouthStateSelector.select(character, 1.3, false)
        )
    }
}
