import chisel3._
import net.gamebub.framework.Core
import net.gamebub.framework.interface._

class BoogieWingsCore extends Module with Core {
  val bwFramePeriod = 1.0 / 57.67
  val (displayClockMin, _) = ClocksV0.getClockDisplayHz(bwFramePeriod)

  val io = IO(new Bundle {
    val clocks = new ClocksV0(
      clockSystemHz = 48_000_000,
      clockDisplayHz = displayClockMin,
      clockSpiHz = 192_000_000
    )
    val video = new VideoV0(
      videoWidth = 320,
      videoHeight = 240,
      colorDepthR = 4,
      colorDepthG = 4,
      colorDepthB = 4,
      framePeriod = bwFramePeriod
    )
    val host  = new HostV0()
    val audio = new AudioV0()
    val input = new InputBasicV0()
    val sdram = new SdramV0(chips = 2)
    val sram  = new SramV0()
  })

  bindExtModule("boogiewings_gamebub_top", io)
}
