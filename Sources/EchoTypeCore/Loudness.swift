/// How loud the wave draws a sound.
public enum Loudness {
  /// Maps decibels, with full scale at 0, onto 0 to 1.
  ///
  /// It runs from -50, about a quiet room through a laptop microphone, to -20, loud speech close
  /// up. Ordinary speech, about -30, lands at about two thirds.
  public static func level(decibels: Double) -> Double {
    min(max((decibels + 50) / 30, 0), 1)
  }
}
