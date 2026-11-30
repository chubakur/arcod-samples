# Stdlib-only answer grader. Comparison is case-insensitive and trims spaces;
# the score is the percentage of correct answers, so 2 of 3 is 67. The caller
# passes the hidden key; this service stores nothing.
def grade(input, io):
    answers = input.get("answers") or []
    key = input.get("key") or []
    pass_score = int(input.get("passScore") or 0)
    if not isinstance(answers, list) or not isinstance(key, list):
        raise ArcError("Invalid")
    if len(key) < 1 or len(key) > 20 or pass_score < 1 or pass_score > 100:
        raise ArcError("Invalid")
    total = len(key)
    correct = 0
    for index in range(min(len(answers), total)):
        if str(answers[index]).strip().lower() == str(key[index]).strip().lower():
            correct += 1
    score = int(round(correct * 100 / total))
    return {
        "score": score,
        "correct": correct,
        "total": total,
        "passed": score >= pass_score,
    }
