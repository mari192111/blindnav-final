#include <SoftwareSerial.h>

const int PIN_BT_RX   = 2;  // Connects to HC-05 TXD
const int PIN_BT_TX   = 3;  // Connects to HC-05 RXD (via 1k/2k voltage divider)
const int PIN_BUTTON  = 7;  // Tactile push button to GND (INPUT_PULLUP)
const int PIN_BUZZER  = 8;  // Buzzer positive terminal
const int PIN_TRIG    = 9;  // HC-SR04 Trigger pin
const int PIN_ECHO    = 10; // HC-SR04 Echo pin

SoftwareSerial btSerial(PIN_BT_RX, PIN_BT_TX);

unsigned long lastDistanceScan = 0;
const unsigned long scanInterval = 100; 
long currentDistanceCm = 0;
bool lastButtonState = HIGH;
unsigned long buttonPressStartTime = 0;
bool longPressTriggered = false;
const unsigned long longPressThreshold = 3000; 
const unsigned long debounceDelay = 50;         
const int BUZZER_WARN_DISTANCE_CM = 35; 


long measureDistanceCm() {
  digitalWrite(PIN_TRIG, LOW);
  delayMicroseconds(2);
  digitalWrite(PIN_TRIG, HIGH);
  delayMicroseconds(10);
  digitalWrite(PIN_TRIG, LOW);

  long duration = pulseIn(PIN_ECHO, HIGH, 25000);

  if (duration == 0) {
    return 400; 
  }
  return duration / 58.2;
}

void setup() {

  Serial.begin(9600);
  btSerial.begin(9600);
  pinMode(PIN_TRIG, OUTPUT);
  pinMode(PIN_ECHO, INPUT);
  pinMode(PIN_BUZZER, OUTPUT);
  pinMode(PIN_BUTTON, INPUT_PULLUP);
  Serial.println(F("--- Smart Cane Hardware Controller Initialized ---"));
  btSerial.println(F("SYS:READY"));
  digitalWrite(PIN_BUZZER, HIGH);
  delay(120);
  digitalWrite(PIN_BUZZER, LOW);
}

void loop() {
  unsigned long currentTime = millis();

  if (currentTime - lastDistanceScan >= scanInterval) {
    lastDistanceScan = currentTime;
    currentDistanceCm = measureDistanceCm();
    btSerial.print(F("DIST:"));
    btSerial.println(currentDistanceCm);

    Serial.print(F("Distance: "));
    Serial.print(currentDistanceCm);
    Serial.println(F(" cm"));

    if (currentDistanceCm > 0 && currentDistanceCm <= BUZZER_WARN_DISTANCE_CM) {
      digitalWrite(PIN_BUZZER, HIGH);
    } else {
      digitalWrite(PIN_BUZZER, LOW);
    }
  }

  bool currentButtonReading = digitalRead(PIN_BUTTON);
  if (currentButtonReading == LOW && lastButtonState == HIGH) {
    buttonPressStartTime = currentTime;
    longPressTriggered = false;
  }

  else if (currentButtonReading == LOW && lastButtonState == LOW) {
    if (!longPressTriggered && (currentTime - buttonPressStartTime >= longPressThreshold)) {
      longPressTriggered = true;
      btSerial.println(F("EVENT:SOS"));
      Serial.println(F(">>> EVENT: SOS Dispatched! <<<"));

      for (int i = 0; i < 3; i++) {
        digitalWrite(PIN_BUZZER, HIGH);
        delay(100);
        digitalWrite(PIN_BUZZER, LOW);
        delay(80);
      }
    }
  }
  
  else if (currentButtonReading == HIGH && lastButtonState == LOW) {
    unsigned long pressDuration = currentTime - buttonPressStartTime;
    if (pressDuration >= debounceDelay && !longPressTriggered) {
      btSerial.println(F("EVENT:BTN_CLICK"));
      Serial.println(F(">>> EVENT: Button Clicked (TFLite Scan Trigger) <<<"));
    }
  }

  lastButtonState = currentButtonReading;
}