import json
import os
import re
import sys

SHA = re.compile(r"^[0-9a-f]{64}$")


def approval():
    import importlib.util
    sys.dont_write_bytecode = True
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "db-apply-approval.py")
    spec = importlib.util.spec_from_file_location("db_apply_approval", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class Answers:
    def __init__(self, source, yes, no, record_name):
        self.source, self.yes, self.no, self.record_name = source, yes, no, record_name

    def picker(self, asked):
        meta = asked.get("metadata")
        questions = asked.get("questions")
        if not isinstance(meta, dict) or not isinstance(questions, list) or len(questions) != 1:
            return None
        q = questions[0] if isinstance(questions[0], dict) else {}
        repo, pr, sha, question = meta.get("repo"), meta.get("pr"), meta.get("sha256"), q.get("question")
        options = q.get("options")
        labels = sorted(o.get("label").strip() for o in options if isinstance(o, dict) and isinstance(o.get("label"), str)) \
            if isinstance(options, list) else []
        if isinstance(pr, str) and pr.isdigit():
            pr = int(pr)
        if (not isinstance(repo, str) or not isinstance(pr, int) or isinstance(pr, bool) or not isinstance(sha, str)
                or not SHA.match(sha) or not isinstance(question, str) or labels != sorted((self.yes, self.no))):
            return None
        return (repo.lower(), pr, sha, question)

    def read(self, transcript, session):
        unread = []
        try:
            asks = approval().answered_asks(transcript, session, self.source, self.yes, unread)
        except Exception as e:  # a transcript or a library that cannot be read covers nothing
            return [], "", type(e).__name__
        answers = [p for p in (self.picker(a) for a in asks) if p is not None]
        return answers, "; ".join(sorted(set(w for _, w in unread))), ""

    def from_transcript(self, transcript, session):
        if not transcript or not session:
            return [], ""
        answers, why, error = self.read(transcript, session)
        if error:
            return [], "this session's transcript could not be read for his answer (%s)" % error
        return answers, why

    def on_record(self, folder):
        out = []
        try:
            with open(os.path.join(folder, self.record_name), "r", encoding="utf-8", errors="replace") as f:
                for line in f:
                    try:
                        e = json.loads(line)
                    except ValueError:
                        continue
                    if isinstance(e, dict) and isinstance(e.get("repo"), str) and isinstance(e.get("pr"), int) \
                            and not isinstance(e.get("pr"), bool) \
                            and isinstance(e.get("sha256"), str) and isinstance(e.get("question"), str):
                        where = [e.get(k) if isinstance(e.get(k), str) else "" for k in ("transcript", "session")]
                        out.append((e["repo"].lower(), e["pr"], e["sha256"], e["question"], where[0], where[1]))
        except FileNotFoundError:
            pass
        return out

    def backed(self, lines):
        answers, why, read = [], [], {}
        for repo, pr, sha, question, transcript, session in lines:
            if not transcript or not session or not os.path.isabs(transcript):
                why.append("it names no transcript and session his answer could be read in")
                continue
            if (transcript, session) not in read:
                read[(transcript, session)] = self.read(transcript, session)
            held, _, error = read[(transcript, session)]
            if (repo, pr, sha, question) in held:
                answers.append((repo, pr, sha, question))
            elif error:
                why.append("the transcript it names could not be read (%s)" % error)
            else:
                why.append("the transcript it names holds no such answer of his")
        return answers, sorted(set(why))

    def keep(self, folder, answers, transcript, session):
        where = (os.path.abspath(transcript), session)
        have = set(self.on_record(folder))
        new = [a + where for a in dict.fromkeys(answers) if a + where not in have]
        if not new:
            return 0
        os.makedirs(folder, mode=0o700, exist_ok=True)
        import time
        text = "".join(json.dumps({"repo": r, "pr": p, "sha256": s, "question": q, "transcript": t, "session": i,
                                   "at": int(time.time())}, ensure_ascii=True) + "\n"
                       for r, p, s, q, t, i in new)
        fd = os.open(os.path.join(folder, self.record_name), os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o600)
        try:
            os.write(fd, text.encode("ascii", "strict"))
        finally:
            os.close(fd)
        return len(new)
