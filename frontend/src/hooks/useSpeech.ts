import { useEffect, useRef, useState } from "react";

type BrowserRecognizer = {
  lang: string;
  interimResults: boolean;
  maxAlternatives: number;
  onresult: (event: { results: ArrayLike<ArrayLike<{ transcript: string }>> }) => void;
  onend: () => void;
  start: () => void;
  stop: () => void;
};

type SpeechWindow = Window & {
  SpeechRecognition?: new () => BrowserRecognizer;
  webkitSpeechRecognition?: new () => BrowserRecognizer;
};

type Props = {
  onResult?: (text: string) => void;
};

export default function useSpeech({ onResult }: Props = {}) {
  const [listening, setListening] = useState(false);
  const recognitionRef = useRef<BrowserRecognizer | null>(null);

  useEffect(() => {
    const browser = window as SpeechWindow;
    const SpeechRecognition = browser.SpeechRecognition ?? browser.webkitSpeechRecognition;
    if (!SpeechRecognition) return;

    const recog = new SpeechRecognition();
    recog.lang = "en-US";
    recog.interimResults = false;
    recog.maxAlternatives = 1;

    recog.onresult = (event) => {
      const transcript = event.results[0][0].transcript;
      onResult?.(transcript);
    };

    recog.onend = () => {
      setListening(false);
    };

    recognitionRef.current = recog;
    return () => {
      recognitionRef.current = null;
      recog.stop();
    };
  }, [onResult]);

  const startListening = () => {
    if (!recognitionRef.current) return alert("SpeechRecognition not supported in this browser.");
    try {
      recognitionRef.current.start();
      setListening(true);
    } catch (e) {
      console.error(e);
    }
  };

  const stopListening = () => {
    recognitionRef.current?.stop();
    setListening(false);
  };

  // simple TTS playback using SpeechSynthesis
  const speak = async (text: string) => {
    if (!("speechSynthesis" in window)) return;
    const utter = new SpeechSynthesisUtterance(text);
    // choose a voice optionally:
    // const voices = speechSynthesis.getVoices();
    // utter.voice = voices.find(v=>v.lang.includes("en")) || voices[0];
    window.speechSynthesis.cancel();
    window.speechSynthesis.speak(utter);
  };

  return { listening, startListening, stopListening, speak };
}
