import { useEffect, useRef, useState } from "react";

type SpeechResultEvent = {
  resultIndex: number;
  results: ArrayLike<{ isFinal: boolean; 0: { transcript: string } }>;
};

type SpeechErrorEvent = { error: string };

type Recognition = {
  continuous: boolean;
  interimResults: boolean;
  lang: string;
  onresult: ((event: SpeechResultEvent) => void) | null;
  onerror: ((event: SpeechErrorEvent) => void) | null;
  onend: (() => void) | null;
  start: () => void;
  stop: () => void;
  abort: () => void;
};

type RecognitionConstructor = new () => Recognition;

declare global {
  interface Window {
    SpeechRecognition?: RecognitionConstructor;
    webkitSpeechRecognition?: RecognitionConstructor;
  }
}

export function useSpeechInput(onTranscript: (value: string) => void) {
  const [isListening, setIsListening] = useState(false);
  const [error, setError] = useState("");
  const recognitionRef = useRef<Recognition | null>(null);
  const callbackRef = useRef(onTranscript);
  const supported = typeof window !== "undefined" && Boolean(window.SpeechRecognition || window.webkitSpeechRecognition);

  useEffect(() => {
    callbackRef.current = onTranscript;
  }, [onTranscript]);

  const stop = () => {
    recognitionRef.current?.stop();
    setIsListening(false);
  };

  const start = (existingTranscript: string) => {
    setError("");
    const Constructor = window.SpeechRecognition || window.webkitSpeechRecognition;
    if (!Constructor) {
      setError("Voice input is not available in this browser. Type or paste a transcript instead.");
      return;
    }
    if (isListening) {
      stop();
      return;
    }

    const recognition = new Constructor();
    recognitionRef.current = recognition;
    recognition.continuous = true;
    recognition.interimResults = true;
    recognition.lang = "en-US";
    const base = existingTranscript.trim();

    recognition.onresult = (event) => {
      let finalText = "";
      let interimText = "";
      for (let index = 0; index < event.results.length; index += 1) {
        const result = event.results[index];
        if (!result) continue;
        if (result.isFinal) finalText += `${result[0].transcript} `;
        else interimText += `${result[0].transcript} `;
      }
      callbackRef.current([base, `${finalText}${interimText}`.trim()].filter(Boolean).join(" "));
    };
    recognition.onerror = (event) => {
      const messages: Record<string, string> = {
        "not-allowed": "Microphone access was blocked. Allow it in browser settings or type instead.",
        "no-speech": "No speech was detected. Try again or type your request.",
        "audio-capture": "No microphone was found. Connect one or type your request.",
      };
      setError(messages[event.error] || "Speech recognition stopped. Your transcript is still in the editor.");
      setIsListening(false);
    };
    recognition.onend = () => setIsListening(false);

    try {
      recognition.start();
      setIsListening(true);
    } catch {
      setError("The microphone could not start. Wait a moment and try again.");
      setIsListening(false);
    }
  };

  useEffect(() => () => recognitionRef.current?.abort(), []);

  return { isListening, supported, error, start, stop, clearError: () => setError("") };
}
