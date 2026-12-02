/**
 * Firebase Cloud Functions for sending push notifications
 *
 * Deploy with: firebase deploy --only functions
 */

// 2nd-gen callable API. Since firebase-functions v6 the root import is v2, whose
// handlers receive a single `request` ({data, auth, ...}) instead of (data, context).
const {onCall, HttpsError} = require("firebase-functions/v2/https");
// Modular Admin SDK entry points (the legacy `admin.*` namespace was removed in v14).
const {initializeApp} = require("firebase-admin/app");
const {getFirestore} = require("firebase-admin/firestore");
const {getMessaging} = require("firebase-admin/messaging");

initializeApp();

// MARK: - Helpers

/**
 * Asserts that the user is authenticated.
 * @param {Object} request The callable request (2nd gen).
 * @throws {HttpsError} If not authenticated.
 */
function assertAuthenticated(request) {
  if (!request || !request.auth) {
    throw new HttpsError(
        "unauthenticated",
        "User must be authenticated",
    );
  }
}

/**
 * Checks that required fields are present in data.
 * @param {Object} data The input data.
 * @param {Array<string>} fields List of required field names.
 * @throws {HttpsError} If a field is missing.
 */
function checkRequired(data, fields) {
  for (const field of fields) {
    if (!data[field]) {
      throw new HttpsError(
          "invalid-argument",
          "Missing required fields",
      );
    }
  }
}

/**
 * Standardized error handling.
 * @param {Error} error The error object.
 * @throws {HttpsError} Always throws internal error.
 */
function handleError(error) {
  console.error("❌ Error sending notification:", error);
  if (error.stack) {
    console.error("Stack trace:", error.stack);
  }
  throw new HttpsError(
      "internal",
      "Failed to send notification: " + error.message,
      error,
  );
}

/**
 * Fetches and filters valid FCM tokens for a list of member IDs.
 * @param {FirebaseFirestore.Firestore} db Firestore instance.
 * @param {Array<string>} memberIds Array of member IDs.
 * @return {Promise<Array<string>>} Array of valid tokens.
 */
async function getTokensForMembers(db, memberIds) {
  const tokens = [];
  for (const memberId of memberIds) {
    try {
      const tokenDoc = await db.collection("fcmTokens").doc(memberId).get();
      if (tokenDoc.exists) {
        const t = tokenDoc.data().token;
        if (t) {
          tokens.push(t);
        }
      }
    } catch (e) {
      console.warn(`Failed to fetch token for member ${memberId}:`, e);
    }
  }
  return tokens;
}

/**
 * 1. Sends notification when manager assigns activity to team member
 * Recipient: Assigned team member
 */
exports.sendActivityAssignedNotification = onCall(
    async (request) => {
      assertAuthenticated(request);
      const data = request.data || {};
      checkRequired(data, ["activityId", "assignedMemberEmail", "assignedMemberName", "message"]);

      const {
        activityId,
        assignedMemberEmail,
        assignedMemberName,
        priority,
        message,
        activityName,
      } = data;

      try {
        const db = getFirestore();
        console.log(`🔍 Looking up FCM token for member email: ${assignedMemberEmail}`);

        const tokens = await getTokensForMembers(db, [assignedMemberEmail]);

        if (tokens.length === 0) {
          console.warn(`No FCM token found for member: ${assignedMemberEmail}`);
          return {
            success: false,
            error: "No FCM token found for member",
          };
        }

        const payload = {
          notification: {
            title: "New Activity Assigned",
            body: message,
          },
          data: {
            type: "activity_assigned",
            activityId: activityId,
            assignedMemberEmail: assignedMemberEmail,
            assignedMemberName: assignedMemberName || "",
            priority: priority || "",
            activityName: activityName || "",
          },
          token: tokens[0],
          apns: {
            payload: {
              aps: {
                sound: "default",
              },
            },
          },
        };

        const response = await getMessaging().send(payload);
        console.log(`✅ Notification sent: ${response}`);

        return {
          success: true,
          messageId: response,
        };
      } catch (error) {
        handleError(error);
      }
    },
);

/**
 * 2. Sends notification when team member starts activity
 * Recipient: Manager
 */
exports.sendActivityStartedNotification = onCall(
    async (request) => {
      assertAuthenticated(request);
      const data = request.data || {};
      checkRequired(data, ["activityId", "managerEmail", "message"]);

      const {
        activityId,
        managerEmail,
        memberName,
        priority,
        message,
        activityName,
      } = data;

      try {
        const db = getFirestore();
        console.log(`🔍 Looking up FCM token for manager: ${managerEmail}`);

        const tokens = await getTokensForMembers(db, [managerEmail]);

        if (tokens.length === 0) {
          console.warn(`No FCM token found for manager: ${managerEmail}`);
          return {
            success: false,
            error: "No FCM token found for manager",
          };
        }

        const payload = {
          notification: {
            title: "Activity Started",
            body: message,
          },
          data: {
            type: "activity_started",
            activityId: activityId,
            memberName: memberName || "",
            priority: priority || "",
            activityName: activityName || "",
          },
          token: tokens[0],
          apns: {
            payload: {
              aps: {
                sound: "default",
              },
            },
          },
        };

        const response = await getMessaging().send(payload);
        console.log(`✅ Notification sent to manager: ${response}`);

        return {
          success: true,
          messageId: response,
        };
      } catch (error) {
        handleError(error);
      }
    },
);

/**
 * 3. Sends notification when team member completes activity (requests approval)
 * Recipient: Manager
 */
exports.sendCompletionRequestedNotification = onCall(
    async (request) => {
      assertAuthenticated(request);
      const data = request.data || {};
      checkRequired(data, ["activityId", "message"]);

      const {
        activityId,
        memberName,
        priority,
        message,
        activityName,
        managerEmail,
      } = data;

      try {
        let token = null;

        if (managerEmail) {
          console.log(`🔍 Looking up FCM token for manager: ${managerEmail}`);
          const db = getFirestore();
          const tokens = await getTokensForMembers(db, [managerEmail]);
          if (tokens.length > 0) {
            token = tokens[0];
          } else {
            console.warn(`⚠️ No FCM token found for manager: ${managerEmail}`);
          }
        }

        const payload = {
          notification: {
            title: "Activity Completed",
            body: message,
          },
          data: {
            type: "completion_requested",
            activityId: activityId,
            memberName: memberName || "",
            priority: priority || "",
            activityName: activityName || "",
          },
          apns: {
            payload: {
              aps: {
                sound: "default",
              },
            },
          },
        };

        let response;
        if (token) {
          payload.token = token;
          response = await getMessaging().send(payload);
          console.log(`✅ Targeted notification sent to manager ${managerEmail}: ${response}`);
        } else {
          console.log("⚠️ Falling back to 'managers' topic");
          payload.topic = "managers";
          response = await getMessaging().send(payload);
          console.log(`✅ Topic notification sent: ${response}`);
        }

        return {
          success: true,
          messageId: response,
        };
      } catch (error) {
        handleError(error);
      }
    },
);

/**
 * 4. Sends notification when manager approves activity completion
 * Recipient: Assigned team member
 */
exports.sendActivityApprovedNotification = onCall(
    async (request) => {
      assertAuthenticated(request);
      const data = request.data || {};
      checkRequired(data, ["activityId", "recipientEmail", "message"]);

      const {
        activityId,
        recipientEmail,
        memberName,
        message,
        activityName,
      } = data;

      try {
        const db = getFirestore();
        console.log(`🔍 Looking up FCM token for recipient: ${recipientEmail}`);
        const tokens = await getTokensForMembers(db, [recipientEmail]);

        if (tokens.length === 0) {
          console.warn(`No FCM token found for recipient: ${recipientEmail}`);
          return {
            success: false,
            error: "No FCM token found for recipient",
          };
        }

        const payload = {
          notification: {
            title: "Activity Approved",
            body: message,
          },
          data: {
            type: "activity_approved",
            activityId: activityId,
            memberName: memberName || "",
            activityName: activityName || "",
          },
          token: tokens[0],
          apns: {
            payload: {
              aps: {
                sound: "default",
              },
            },
          },
        };

        const response = await getMessaging().send(payload);
        console.log(`✅ Approval notification sent to recipient: ${response}`);

        return {
          success: true,
          messageId: response,
        };
      } catch (error) {
        handleError(error);
      }
    },
);

/**
 * 5. Sends notification when manager rejects activity completion
 * Recipient: Assigned team member
 */
exports.sendActivityRejectedNotification = onCall(
    async (request) => {
      assertAuthenticated(request);
      const data = request.data || {};
      checkRequired(data, ["activityId", "recipientEmail", "message"]);

      const {
        activityId,
        recipientEmail,
        memberName,
        message,
        activityName,
      } = data;

      try {
        const db = getFirestore();
        console.log(`🔍 Looking up FCM token for recipient: ${recipientEmail}`);
        const tokens = await getTokensForMembers(db, [recipientEmail]);

        if (tokens.length === 0) {
          console.warn(`No FCM token found for recipient: ${recipientEmail}`);
          return {
            success: false,
            error: "No FCM token found for recipient",
          };
        }

        const payload = {
          notification: {
            title: "Activity Sent Back",
            body: message,
          },
          data: {
            type: "activity_rejected",
            activityId: activityId,
            memberName: memberName || "",
            activityName: activityName || "",
          },
          token: tokens[0],
          apns: {
            payload: {
              aps: {
                sound: "default",
              },
            },
          },
        };

        const response = await getMessaging().send(payload);
        console.log(`✅ Rejection notification sent to recipient: ${response}`);

        return {
          success: true,
          messageId: response,
        };
      } catch (error) {
        handleError(error);
      }
    },
);
