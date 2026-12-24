import fs from "fs";
import os from "os";
import path from "path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const LOG_MAX_BYTES = 8 * 1024 * 1024;

describe("server logger file sink", () => {
  let tempRoot: string;
  let logDir: string;
  let logFile: string;

  beforeEach(() => {
    tempRoot = fs.mkdtempSync(path.join(os.tmpdir(), "morphlex-logger-test-"));
    logDir = path.join(tempRoot, "logs");
    logFile = path.join(logDir, "app.log");
    vi.stubEnv("KIMI_LOG_DIR", logDir);
    vi.stubEnv("KIMI_LOG_FILE", logFile);
    vi.spyOn(console, "log").mockImplementation(() => {});
  });

  afterEach(() => {
    vi.resetModules();
    vi.unstubAllEnvs();
    vi.restoreAllMocks();
    fs.rmSync(tempRoot, { recursive: true, force: true });
  });

  it("does not rotate a log through a symbolic link", async () => {
    fs.mkdirSync(logDir, { mode: 0o700 });
    const target = path.join(tempRoot, "target.log");
    fs.writeFileSync(target, "");
    fs.truncateSync(target, LOG_MAX_BYTES + 1);
    fs.symlinkSync(target, logFile);

    const { log } = await import("./logger");
    log.info("must not reach the target");

    expect(fs.statSync(target).size).toBe(LOG_MAX_BYTES + 1);
  });

  it("does not create a log through a symbolic-link directory", async () => {
    const targetDir = path.join(tempRoot, "target");
    fs.mkdirSync(targetDir);
    fs.symlinkSync(targetDir, logDir);

    const { log } = await import("./logger");
    log.info("must not reach the target");

    expect(fs.existsSync(path.join(targetDir, "app.log"))).toBe(false);
  });

  it("removes group and other permissions from an existing log file", async () => {
    fs.mkdirSync(logDir, { mode: 0o700 });
    fs.writeFileSync(logFile, "", { mode: 0o644 });
    fs.chmodSync(logFile, 0o644);

    const { log } = await import("./logger");
    log.info("private entry");

    expect(fs.readFileSync(logFile, "utf8")).toContain("private entry");
    expect(fs.statSync(logFile).mode & 0o777).toBe(0o600);
  });

  it("removes group and other permissions from an existing log directory", async () => {
    fs.mkdirSync(logDir, { mode: 0o755 });
    fs.chmodSync(logDir, 0o755);

    const { log } = await import("./logger");
    log.info("private entry");

    expect(fs.statSync(logDir).mode & 0o777).toBe(0o700);
  });

  it("recreates the log file when it is removed after initialization", async () => {
    const { log } = await import("./logger");
    log.info("first entry");
    fs.unlinkSync(logFile);

    log.info("replacement entry");

    expect(fs.existsSync(logFile)).toBe(true);
    expect(fs.readFileSync(logFile, "utf8")).toContain("replacement entry");
  });

  it("still rotates a regular log file at the byte budget", async () => {
    fs.mkdirSync(logDir, { mode: 0o700 });
    fs.writeFileSync(logFile, "", { mode: 0o600 });
    fs.truncateSync(logFile, LOG_MAX_BYTES + 1);

    const { log } = await import("./logger");
    log.info("newest entry");

    const contents = fs.readFileSync(logFile, "utf8");
    expect(contents).toContain("app.log exceeded its size budget; truncated");
    expect(contents).toContain("newest entry");
    expect(fs.statSync(logFile).size).toBeLessThan(LOG_MAX_BYTES);
  });
});
