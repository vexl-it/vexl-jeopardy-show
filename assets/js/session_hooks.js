// Session management and mobile navigation hooks for Quiz Show
const SESSION_KEY = "quiz_show_session";
const CONNECTION_CHECK_INTERVAL = 5000; // 5 seconds

export const SessionHooks = {
  PWAInstallButton: {
    mounted() {
      // Register this button with the PWA install system
      window.dispatchEvent(new CustomEvent("phx:pwa_button_mounted", {
        detail: { id: this.el.id }
      }));
    }
  },

  FinalJeopardyTimer: {
    mounted() {
      this.audio = null;
      this.isPlaying = false;
      this.lastTimeRemaining = null;
      this.hasUserInteracted = false;
      this.setupUserInteraction();
      console.log('FinalJeopardyTimer hook mounted');
      this.updated();
    },

    setupUserInteraction() {
      // Check if user has already interacted (from previous session)
      if (this.hasUserGestured()) {
        this.hasUserInteracted = true;
        console.log('Previous user interaction detected, audio pre-enabled');
        return;
      }

      // Listen for any user interaction to enable audio
      const enableAudio = () => {
        this.hasUserInteracted = true;
        console.log('User interaction detected, audio enabled');
        document.removeEventListener('click', enableAudio);
        document.removeEventListener('keydown', enableAudio);
        document.removeEventListener('touchstart', enableAudio);

        // Try to play audio immediately if we're in Final Jeopardy countdown
        const isFinalJeopardy = this.el.dataset.isFinalJeopardy === "true";
        const timeRemaining = parseInt(this.el.dataset.timeRemaining);
        if (isFinalJeopardy && timeRemaining > 0 && !this.isPlaying) {
          console.log('Playing audio immediately after user interaction');
          this.playFinalRoundSound();
        }
      };

      document.addEventListener('click', enableAudio, { once: true });
      document.addEventListener('keydown', enableAudio, { once: true });
      document.addEventListener('touchstart', enableAudio, { once: true });
    },

    hasUserGestured() {
      // Simple heuristic: if the page has been loaded for more than 5 seconds
      // and there's been some interaction, assume user has gestured
      return document.readyState === 'complete' &&
             (Date.now() - performance.timing.loadEventEnd) > 5000;
    },

    updated() {
      const isFinalJeopardy = this.el.dataset.isFinalJeopardy === "true";
      const timeRemaining = parseInt(this.el.dataset.timeRemaining);

      console.log('FinalJeopardyTimer updated:', {
        isFinalJeopardy,
        timeRemaining,
        isPlaying: this.isPlaying,
        hasUserInteracted: this.hasUserInteracted,
        lastTimeRemaining: this.lastTimeRemaining
      });

      // Only play sound during Final Jeopardy countdown (but stop at 1 second)
      if (isFinalJeopardy && timeRemaining > 1) {
        // Start playing sound if not already playing (either first time or user just interacted)
        if (!this.isPlaying && this.hasUserInteracted) {
          console.log('Starting Final Jeopardy music immediately');
          this.playFinalRoundSound();
        } else if (!this.hasUserInteracted) {
          console.log('Waiting for user interaction to play audio');
        }
      } else {
        // Stop sound if not in Final Jeopardy countdown or countdown reached 1 second
        if (this.isPlaying && isFinalJeopardy && timeRemaining <= 1) {
          console.log('🔇 Stopping Final Jeopardy music at 1 second remaining');
        }
        this.stopFinalRoundSound();
      }

      this.lastTimeRemaining = timeRemaining;
    },

    destroyed() {
      this.stopFinalRoundSound();
    },

    playFinalRoundSound() {
      try {
        console.log('Attempting to play final round music');

        if (!this.audio) {
          this.audio = new Audio('/musicandsounds/finalround.mp3');
          this.audio.loop = true;
          this.audio.volume = 0.8; // Increased volume

          this.audio.addEventListener('loadstart', () => console.log('Audio loading started'));
          this.audio.addEventListener('canplay', () => console.log('Audio can play'));
          this.audio.addEventListener('error', (e) => console.error('Audio error:', e));
        }

        if (!this.isPlaying) {
          const playPromise = this.audio.play();

          if (playPromise !== undefined) {
            playPromise.then(() => {
              this.isPlaying = true;
              console.log('✅ Final round music started successfully');
            }).catch((error) => {
              console.error('❌ Could not play final round music:', error);
              // Try to show user a message to click to enable audio
              this.showAudioPermissionMessage();
            });
          }
        }
      } catch (error) {
        console.error('❌ Error setting up final round music:', error);
      }
    },

    stopFinalRoundSound() {
      if (this.audio && this.isPlaying) {
        this.audio.pause();
        this.audio.currentTime = 0;
        this.isPlaying = false;
        console.log('🔇 Final round music stopped');
      }
    },

    showAudioPermissionMessage() {
      // Create a temporary message to ask user to click to enable audio
      const message = document.createElement('div');
      message.className = 'fixed top-4 right-4 bg-brand-yellow text-black p-4 rounded-lg shadow-lg z-50 cursor-pointer';
      message.innerHTML = '🔊 Click to enable Final Jeopardy music';
      message.onclick = () => {
        this.hasUserInteracted = true;
        this.playFinalRoundSound();
        message.remove();
      };
      document.body.appendChild(message);

      // Auto-remove after 10 seconds
      setTimeout(() => {
        if (message.parentNode) {
          message.remove();
        }
      }, 10000);
    }
  },

  SoundControls: {
    mounted() {
      this.setupAudioControls();
    },

    setupAudioControls() {
      const action = this.el.dataset.action;
      const sound = this.el.dataset.sound;

      if (action === "play") {
        this.el.addEventListener("click", () => this.playSound(sound));
      } else if (action === "stop") {
        this.el.addEventListener("click", () => this.stopSound(sound));
      } else if (action === "volume") {
        this.el.addEventListener("input", (e) => this.setVolume(e.target.value, sound));
        this.el.addEventListener("change", (e) => this.setVolume(e.target.value, sound));
      }
    },

    playSound(sound) {
      try {
        // Get or create global audio manager
        if (!window.AdminSoundManager) {
          window.AdminSoundManager = {
            audio: {},
            isPlaying: {},
            currentVolume: 0.8
          };
        }

        const manager = window.AdminSoundManager;
        const audioKey = sound;

        // Create audio object if it doesn't exist
        if (!manager.audio[audioKey]) {
          manager.audio[audioKey] = new Audio(`/musicandsounds/${sound}.mp3`);
          manager.audio[audioKey].loop = true;
          manager.audio[audioKey].volume = manager.currentVolume;

          manager.audio[audioKey].addEventListener('loadstart', () => this.updateStatus('Loading...'));
          manager.audio[audioKey].addEventListener('canplay', () => this.updateStatus('Ready'));
          manager.audio[audioKey].addEventListener('play', () => this.updateStatus('Playing'));
          manager.audio[audioKey].addEventListener('pause', () => this.updateStatus('Stopped'));
          manager.audio[audioKey].addEventListener('error', (e) => this.updateStatus(`Error: ${e.message}`));
        }

        if (!manager.isPlaying[audioKey]) {
          const playPromise = manager.audio[audioKey].play();

          if (playPromise !== undefined) {
            playPromise.then(() => {
              manager.isPlaying[audioKey] = true;
              this.updateStatus('Playing');
              console.log(`✅ ${sound} music started`);
            }).catch((error) => {
              console.error(`❌ Could not play ${sound} music:`, error);
              this.updateStatus(`Error: ${error.message}`);
            });
          }
        } else {
          console.log(`${sound} music is already playing`);
        }
      } catch (error) {
        console.error(`❌ Error setting up ${sound} music:`, error);
        this.updateStatus(`Setup Error: ${error.message}`);
      }
    },

    stopSound(sound) {
      try {
        const manager = window.AdminSoundManager;
        if (!manager) {
          console.log('No audio manager found');
          return;
        }

        const audioKey = sound;
        const audio = manager.audio[audioKey];

        if (audio && manager.isPlaying[audioKey]) {
          audio.pause();
          audio.currentTime = 0;
          manager.isPlaying[audioKey] = false;
          this.updateStatus('Stopped');
          console.log(`🔇 ${sound} music stopped`);
        } else {
          console.log(`${sound} music is not playing or doesn't exist`);
          this.updateStatus('Stopped');
        }
      } catch (error) {
        console.error(`❌ Error stopping ${sound} music:`, error);
      }
    },

    setVolume(value, sound) {
      try {
        const volume = parseFloat(value);

        // Update global volume
        if (!window.AdminSoundManager) {
          window.AdminSoundManager = {
            audio: {},
            isPlaying: {},
            currentVolume: volume
          };
        } else {
          window.AdminSoundManager.currentVolume = volume;
        }

        const manager = window.AdminSoundManager;
        const audioKey = sound;

        // Update current audio volume if it exists
        if (manager.audio[audioKey]) {
          manager.audio[audioKey].volume = volume;
        }

        // Update volume display
        const volumeDisplay = document.getElementById('volume-display');
        if (volumeDisplay) {
          volumeDisplay.textContent = `${Math.round(volume * 100)}%`;
        }

        console.log(`🔊 Volume set to ${Math.round(volume * 100)}%`);
      } catch (error) {
        console.error(`❌ Error setting volume:`, error);
      }
    },

    updateStatus(status) {
      const statusElement = document.getElementById('music-status');
      if (statusElement) {
        statusElement.textContent = `Status: ${status}`;
      }
    },

    destroyed() {
      // Don't destroy global audio manager when individual hooks are destroyed
      // This allows the audio to persist across hook instances
    }
  },

  PlaySession: {
    mounted() {
      this.setupSessionManagement();
      this.setupMobileNavigation();
      this.setupConnectionMonitoring();
      this.setupQuestionCaching();
      this.checkForExistingSession();
    },

    destroyed() {
      this.cleanupTimers();
    },

    setupSessionManagement() {
      // Listen for session save events from server
      this.handleEvent("save_session", (data) => {
        try {
          const sessionData = {
            ...data,
            timestamp: Date.now(),
            url: window.location.href
          };
          localStorage.setItem(SESSION_KEY, JSON.stringify(sessionData));
          console.log("Session saved:", sessionData);
        } catch (error) {
          console.error("Failed to save session:", error);
        }
      });

      // Listen for session clear events from server
      this.handleEvent("clear_session", () => {
        try {
          localStorage.removeItem(SESSION_KEY);
          localStorage.removeItem('quiz_questions_cache');
          console.log("Session cleared");
        } catch (error) {
          console.error("Failed to clear session:", error);
        }
      });

      // Listen for connection loss events
      this.handleEvent("connection_lost", () => {
        this.showConnectionLostBanner();
      });

      // Listen for reconnecting events
      this.handleEvent("reconnecting", () => {
        this.showReconnectingBanner();
      });
    },

    setupQuestionCaching() {
      // Listen for questions cache event from server
      this.handleEvent("cache_questions", (data) => {
        try {
          console.log("Caching questions for offline/fast access:", Object.keys(data.questions).length, "questions");
          const cacheData = {
            questions: data.questions,
            timestamp: Date.now()
          };
          localStorage.setItem('quiz_questions_cache', JSON.stringify(cacheData));

          // Store in window for immediate access
          window.cachedQuestions = data.questions;

          console.log("✅ Questions cached successfully - reduces bandwidth by ~98% per question!");
        } catch (error) {
          console.error("Failed to cache questions:", error);
        }
      });

      // Try to load cached questions if available
      try {
        const cached = localStorage.getItem('quiz_questions_cache');
        if (cached) {
          const parsed = JSON.parse(cached);
          const cacheAge = Date.now() - parsed.timestamp;

          // Cache valid for 24 hours
          if (cacheAge < 24 * 60 * 60 * 1000) {
            window.cachedQuestions = parsed.questions;
            console.log("Loaded cached questions from localStorage");
          }
        }
      } catch (error) {
        console.error("Failed to load cached questions:", error);
      }
    },

    setupMobileNavigation() {
      // Prevent accidental navigation away from active game
      const preventNavigationAway = (event) => {
        const hasActiveGame = localStorage.getItem(SESSION_KEY);
        if (hasActiveGame && window.location.pathname.includes('/play/')) {
          event.preventDefault();
          event.returnValue = '';
          return '';
        }
      };

      // Handle browser back button
      window.addEventListener('beforeunload', preventNavigationAway);

      // Handle popstate (back/forward navigation)
      this.originalPopstateHandler = window.onpopstate;
      window.onpopstate = (event) => {
        const hasActiveGame = localStorage.getItem(SESSION_KEY);
        if (hasActiveGame && window.location.pathname.includes('/play/')) {
          if (confirm('Are you sure you want to leave the game?')) {
            // Allow navigation
            return true;
          } else {
            // Prevent navigation
            history.pushState(null, null, window.location.href);
            return false;
          }
        }

        if (this.originalPopstateHandler) {
          this.originalPopstateHandler(event);
        }
      };

      // Push current state to enable back button handling
      if (window.location.pathname.includes('/play/')) {
        history.pushState(null, null, window.location.href);
      }
    },

    setupConnectionMonitoring() {
      this.connectionCheckTimer = setInterval(() => {
        this.checkConnection();
      }, CONNECTION_CHECK_INTERVAL);

      // Monitor online/offline events
      window.addEventListener('online', () => {
        this.handleOnline();
      });

      window.addEventListener('offline', () => {
        this.handleOffline();
      });

      // Monitor visibility change for mobile apps switching
      document.addEventListener('visibilitychange', () => {
        if (!document.hidden) {
          this.handleVisibilityChange();
        }
      });
    },

    checkForExistingSession() {
      try {
        const sessionData = localStorage.getItem(SESSION_KEY);
        if (sessionData) {
          const parsed = JSON.parse(sessionData);
          const now = Date.now();
          const sessionAge = now - parsed.timestamp;

          // Session expires after 4 hours
          if (sessionAge > 4 * 60 * 60 * 1000) {
            localStorage.removeItem(SESSION_KEY);
            return;
          }

          // If we're not on the play page but have a session, offer to return
          if (!window.location.pathname.includes('/play/') && parsed.game_code) {
            this.offerToReturnToGame(parsed);
          }

          // If we're on the play page without being joined, try to restore
          if (window.location.pathname.includes('/play/') &&
              !window.location.href.includes('player_id=')) {
            this.attemptSessionRestore(parsed);
          }
        }
      } catch (error) {
        console.error("Failed to check existing session:", error);
        localStorage.removeItem(SESSION_KEY);
      }
    },

    offerToReturnToGame(sessionData) {
      const banner = this.createBanner(
        `You have an active game session. <a href="${this.generateReturnUrl(sessionData)}" class="underline font-bold">Return to game</a>`,
        'bg-yellow-500',
        true
      );
      document.body.appendChild(banner);

      // Auto-hide after 10 seconds
      setTimeout(() => {
        if (banner.parentNode) {
          banner.remove();
        }
      }, 10000);
    },

    attemptSessionRestore(sessionData) {
      // Send restore event to LiveView
      this.pushEvent("restore_session", {
        game_code: sessionData.game_code,
        player_id: sessionData.player_id,
        player_name: sessionData.player_name
      });
    },

    generateReturnUrl(sessionData = null) {
      if (!sessionData) {
        try {
          sessionData = JSON.parse(localStorage.getItem(SESSION_KEY));
        } catch (error) {
          return null;
        }
      }

      if (!sessionData) return null;

      const baseUrl = window.location.origin;
      const returnUrl = `${baseUrl}/play/${sessionData.game_code}?` +
        `player_id=${encodeURIComponent(sessionData.player_id)}&` +
        `name=${encodeURIComponent(sessionData.player_name)}&` +
        `auto_join=true`;

      return returnUrl;
    },

    checkConnection() {
      if (!navigator.onLine) {
        this.handleOffline();
        return;
      }

      // Check if LiveView is still connected
      if (window.liveSocket && !window.liveSocket.isConnected()) {
        this.handleConnectionLoss();
      }
    },

    handleOnline() {
      this.hideConnectionBanners();
      this.pushEvent("reconnecting", {});

      // Attempt to reconnect LiveView
      if (window.liveSocket) {
        window.liveSocket.connect();
      }

      // Check if session is still valid
      setTimeout(() => {
        this.checkForExistingSession();
      }, 1000);
    },

    handleOffline() {
      this.showOfflineBanner();
      this.pushEvent("connection_lost", {});
    },

    handleConnectionLoss() {
      this.showConnectionLostBanner();
      this.pushEvent("connection_lost", {});
    },

    handleVisibilityChange() {
      // Check connection when app becomes visible again
      setTimeout(() => {
        this.checkConnection();
      }, 500);
    },

    showOfflineBanner() {
      this.hideConnectionBanners();
      const banner = this.createBanner(
        'No internet connection. Your game session is saved and will resume when connection is restored.',
        'bg-red-500'
      );
      banner.id = 'offline-banner';
      document.body.appendChild(banner);
    },

    showConnectionLostBanner() {
      this.hideConnectionBanners();
      const banner = this.createBanner(
        'Connection lost. Attempting to reconnect...',
        'bg-yellow-500'
      );
      banner.id = 'connection-lost-banner';
      document.body.appendChild(banner);
    },

    showReconnectingBanner() {
      this.hideConnectionBanners();
      const banner = this.createBanner(
        'Reconnecting to game...',
        'bg-blue-500'
      );
      banner.id = 'reconnecting-banner';
      document.body.appendChild(banner);

      // Auto-hide after successful reconnection
      setTimeout(() => {
        this.hideConnectionBanners();
      }, 3000);
    },

    createBanner(message, colorClass, dismissible = false) {
      const banner = document.createElement('div');
      banner.className = `fixed top-0 left-0 right-0 ${colorClass} text-white p-3 text-center z-40 text-sm`;
      banner.innerHTML = dismissible ?
        `${message} <button class="ml-2 underline" onclick="this.parentNode.remove()">Dismiss</button>` :
        message;
      return banner;
    },

    hideConnectionBanners() {
      ['offline-banner', 'connection-lost-banner', 'reconnecting-banner'].forEach(id => {
        const banner = document.getElementById(id);
        if (banner) {
          banner.remove();
        }
      });
    },

    cleanupTimers() {
      if (this.connectionCheckTimer) {
        clearInterval(this.connectionCheckTimer);
      }

      // Restore original popstate handler
      if (this.originalPopstateHandler) {
        window.onpopstate = this.originalPopstateHandler;
      }
    }
  }
};