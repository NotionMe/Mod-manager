/// What a question's window was answered with: [given], or its own way of saying no (Don't install, Skip this update).
/// Closing the window answers nothing, which is null in its place.
class WindowAnswer<T extends Object> {
  const WindowAnswer(T this.given);

  const WindowAnswer.declined() : given = null;

  final T? given;

  bool get declined => given == null;
}
