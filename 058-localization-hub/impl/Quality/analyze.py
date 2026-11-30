# Stdlib-only quality gate. Placeholders must survive, and a glossary pair
# ("source=target") is enforced when its source term appears in the source.
# The score is 100 minus the failed rules; the Node edge decides < 80 is a
# human review, >= 80 passes automatically.
def analyze(input, io):
    source = str(input.get("sourceText") or "")
    target = str(input.get("translatedText") or "")
    glossary = str(input.get("glossary") or "")
    locale = str(input.get("locale") or "")
    if not target:
        raise ArcError("Invalid")

    def placeholders(value):
        found = []
        rest = value
        while "{" in rest:
            head, rest = rest.split("{", 1)
            if "}" not in rest:
                break
            token, rest = rest.split("}", 1)
            token = token.strip()
            if token:
                found.append("{" + token + "}")
        return found

    issues = []
    score = 100
    source_tokens = placeholders(source)
    target_tokens = placeholders(target)
    for token in source_tokens:
        if token not in target_tokens:
            issues.append("missing placeholder " + token)
            score -= 40
    for token in target_tokens:
        if token not in source_tokens:
            issues.append("unexpected placeholder " + token)
            score -= 20

    for pair in glossary.split(","):
        if "=" not in pair:
            continue
        source_term, target_term = pair.split("=", 1)
        source_term = source_term.strip()
        target_term = target_term.strip()
        if not source_term or not target_term:
            continue
        if source_term.lower() in source.lower() and target_term.lower() not in target.lower():
            issues.append("glossary term missing: " + target_term)
            score -= 30

    if len(target) > 600:
        issues.append("translation is too long")
        score -= 10
    if score < 0:
        score = 0
    return {"score": score, "issues": issues, "suggestion": target, "locale": locale}
