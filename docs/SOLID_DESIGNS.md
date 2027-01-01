# Editable 3D designs

In Library → 3D, choose Design a part, or ask a Work chat to create an editable CAD model. A local file ending in `.cad.json` opens directly from its chat or Library. The editor can add and subtract shapes, resize, translate, rotate, save a new copy in the current local chat and export binary STL or editable JSON to Files. Saving a copy leaves pending versions untouched. No scene or design is published.

Example plate with a through-hole, in millimetres, with Y pointing up

```json
{"parts":[{"shape":"box","size":[100,12,60]},{"shape":"cylinder","size":[10,16],"cut":true}]}
```

A part has a shape, size, optional center [x,y,z], optional rotation [pitch,yaw,roll] in Euclid degrees and optional cut. Size is [width,height,depth] for box, [radius,height] for cylinder and [radius] for sphere. The editor combines parts in order. Cylinder and sphere surfaces are polygon approximations. The STL rotates Y up to Z up and places the lowest point on the bed. Set the slicer to millimetres. Confirm dimensions and printability before fabrication. A closed mesh alone does not establish strength or printer suitability.

Each design is limited to 16 KiB, 16 parts and 0.1–5,000 mm sizes. The builder checks for cancellation, a four-second cooperative deadline, 20,000 intermediate polygons and a 4 MB output limit. The only input to the mesh engine is numeric geometry. STL and JSON export require a user gesture.

The editor renders the closed mesh locally with a depth buffer. Drag to turn it, pinch to zoom and double-tap to reset. Each frame is capped at 1,024 pixels per side and 24 million pixel visits.

On ARKit world-tracking devices, tap the AR icon to allow camera access and place the current design at physical scale on a detected horizontal plane. Tap again to reposition. The app tears down the AR session on leaving the view or leaving the foreground. Camera frames remain in the live preview. Real-device scale and placement require physical verification.

From a supported RoomPlan scan, choose Preview size in 3D beside a measured object. This opens an editable box with the estimated outer dimensions converted from metres to millimetres. You can place it on another surface using AR or export it to Files. The box represents occupied space. It omits surface details, object shape, and the original world position. Placement starts a fresh local session. Closing the editor returns to the review and leaves attachment and sending under your control.
