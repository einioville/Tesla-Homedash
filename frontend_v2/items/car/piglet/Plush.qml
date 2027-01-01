import QtQuick
import QtQuick3D

import "Motion.js" as Motion
import "Body.js" as Body

Node {
    id: root
    objectName: "Piglet"

    function rotationFor(a) {
        return Qt.quaternion(a[3], a[0], a[1], a[2])
    }
    function pose(frame) {
        const p = Body.animate(frame, Motion.clips)
        root.eulerRotation = Qt.vector3d(frame.tilt * 180 / Math.PI, 0, 0)
        hips.position = Qt.vector3d(p.hips.x, p.hips.y, p.hips.z)
        const lids = Qt.vector3d(1, p.eye, 1)
        blink_L.scale = lids
        blink_R.scale = lids
        chest.rotation = rotationFor(p.upper[0])
        head.rotation = rotationFor(p.upper[1])
        ear_L.rotation = rotationFor(p.upper[2])
        tip_L.rotation = rotationFor(p.upper[3])
        ear_R.rotation = rotationFor(p.upper[4])
        tip_R.rotation = rotationFor(p.upper[5])
        arm_L.rotation = rotationFor(p.upper[6])
        paw_L.rotation = rotationFor(p.upper[7])
        arm_R.rotation = rotationFor(p.upper[8])
        paw_R.rotation = rotationFor(p.upper[9])
        thigh_L.rotation = rotationFor(p.left[0])
        shin_L.rotation = rotationFor(p.left[1])
        foot_L.rotation = rotationFor(p.left[2])
        thigh_R.rotation = rotationFor(p.right[0])
        shin_R.rotation = rotationFor(p.right[1])
        foot_R.rotation = rotationFor(p.right[2])
    }

    // Resources
    Texture {
        id: velour
        generateMipmaps: true
        mipFilter: Texture.Linear
        source: "maps/Velour.jpg"
    }
    Texture {
        id: nap
        generateMipmaps: true
        mipFilter: Texture.Linear
        source: "maps/Nap.jpg"
    }
    PrincipledMaterial {
        id: fabric
        objectName: "Rose • brushed velour"
        baseColorMap: velour
        roughness: 0.8899999856948853
        normalMap: nap
        normalStrength: 0.6700000166893005
        alphaMode: PrincipledMaterial.Opaque
    }
    Skin {
        id: plushSkin
        joints: [
            hips,
            chest,
            arm_L,
            paw_L,
            arm_R,
            paw_R,
            head,
            blink_L,
            blink_R,
            ear_L,
            tip_L,
            ear_R,
            tip_R,
            thigh_L,
            shin_L,
            foot_L,
            thigh_R,
            shin_R,
            foot_R
        ]
        inverseBindPoses: [
            Qt.matrix4x4(1, 0, 0, 0, 0, 1, 0, -0.13085, 0, 0, 1, 0, 0, 0, 0, 1),
            Qt.matrix4x4(1, 0, 0, 0, 0, 1, 0, -0.18618, 0, 0, 1, 0, 0, 0, 0, 1),
            Qt.matrix4x4(0.70964, 0.462971, 0.531102, -0.187776, 0.531102, -0.846827, 0.0285538, 0.196531, 0.462971, 0.261806, -0.846827, -0.11114, 0, 0, 0, 1),
            Qt.matrix4x4(0.879646, 0.365143, 0.304786, -0.185649, 0.304786, -0.924689, 0.228159, 0.169063, 0.365142, -0.107805, -0.924689, -0.0172816, 0, 0, 0, 1),
            Qt.matrix4x4(0.70964, -0.462971, -0.531102, 0.187776, -0.531102, -0.846827, 0.0285538, 0.196531, -0.462971, 0.261806, -0.846827, -0.11114, 0, 0, 0, 1),
            Qt.matrix4x4(0.879646, -0.365143, -0.304786, 0.185649, -0.304786, -0.924689, 0.228159, 0.169063, -0.365142, -0.107805, -0.924689, -0.0172816, 0, 0, 0, 1),
            Qt.matrix4x4(1, 0, 0, 0, 0, 1, 0, -0.32538, 0, 0, 1, 0, 0, 0, 0, 1),
            Qt.matrix4x4(1, 0, 0, -0.0319, 0, 1, 0, -0.450254, 0, 0, 1, -0.086304, 0, 0, 0, 1),
            Qt.matrix4x4(1, 0, 0, 0.0319, 0, 1, 0, -0.450254, 0, 0, 1, -0.086304, 0, 0, 0, 1),
            Qt.matrix4x4(0.921527, -0.263462, 0.285265, 0.0911011, 0.285265, 0.957734, -0.036994, -0.485822, -0.263462, 0.115467, 0.957734, -0.0446893, 0, 0, 0, 1),
            Qt.matrix4x4(0.827037, -0.381479, 0.412896, 0.163862, 0.412896, 0.910665, 0.0143367, -0.537766, -0.381479, 0.158626, 0.910665, -0.0616892, 0, 0, 0, 1),
            Qt.matrix4x4(0.45664, 0.478431, -0.750056, -0.210858, -0.750056, 0.660427, -0.03538, -0.359163, 0.478431, 0.57874, 0.660427, -0.256958, 0, 0, 0, 1),
            Qt.matrix4x4(0.687632, 0.469344, -0.553966, -0.180882, -0.553965, 0.832354, 0.0175749, -0.504115, 0.469344, 0.294793, 0.832354, -0.105211, 0, 0, 0, 1),
            Qt.matrix4x4(1, 0, 0, -0.057188, 0, -0.935432, 0.353506, 0.12343, 0, -0.353506, -0.935432, 0.0466452, 0, 0, 0, 1),
            Qt.matrix4x4(1, 0, 0, -0.057188, 0, -0.935432, -0.353506, 0.0834345, 0, 0.353506, -0.935432, -0.0113794, 0, 0, 0, 1),
            Qt.matrix4x4(-0.336929, 0.904071, 0.262935, -0.00983371, 0.262934, -0.177804, 0.948288, -0.00931318, 0.904071, 0.388641, -0.177804, -0.0642123, 0, 0, 0, 1),
            Qt.matrix4x4(1, 0, 0, 0.057188, 0, -0.935432, 0.353506, 0.12343, 0, -0.353506, -0.935432, 0.0466452, 0, 0, 0, 1),
            Qt.matrix4x4(1, 0, 0, 0.057188, 0, -0.935432, -0.353506, 0.0834345, 0, 0.353506, -0.935432, -0.0113794, 0, 0, 0, 1),
            Qt.matrix4x4(-0.336929, -0.904071, -0.262935, 0.00983371, -0.262934, -0.177804, 0.948288, -0.00931318, -0.904071, 0.388641, -0.177804, -0.0642123, 0, 0, 0, 1)
        ]
    }

    // Nodes:
    Node {
        id: piglet
        objectName: "Piglet"
        Model {
            id: plush
            objectName: "Plush"
            source: "meshes/cotton_velour_mesh.mesh"
            skin: plushSkin
            materials: [
                fabric
            ]
        }
        Node {
            id: hips
            objectName: "Hips"
            position: Qt.vector3d(0, 0.13085, 0)
            Node {
                id: chest
                objectName: "Chest"
                position: Qt.vector3d(0, 0.0553303, 0)
                Node {
                    id: arm_L
                    objectName: "Arm.L"
                    position: Qt.vector3d(0.08033, 0.09628, 0)
                    rotation: Qt.quaternion(-0.0632189, 0.922401, 0.269425, 0.269425)
                    scale: Qt.vector3d(1, 1, 1)
                    Node {
                        id: paw_L
                        objectName: "Paw.L"
                        position: Qt.vector3d(-7.45058e-09, 0.0710937, -2.79397e-09)
                        rotation: Qt.quaternion(0.978579, -0.141279, -0.134542, 0.0657362)
                        scale: Qt.vector3d(1, 1, 1)
                    }
                }
                Node {
                    id: arm_R
                    objectName: "Arm.R"
                    position: Qt.vector3d(-0.08033, 0.09628, 0)
                    rotation: Qt.quaternion(-0.0632189, 0.922401, -0.269425, -0.269425)
                    scale: Qt.vector3d(1, 1, 1)
                    Node {
                        id: paw_R
                        objectName: "Paw.R"
                        position: Qt.vector3d(7.45058e-09, 0.0710937, -2.79397e-09)
                        rotation: Qt.quaternion(0.978579, -0.141279, 0.134542, -0.0657362)
                        scale: Qt.vector3d(1, 1, 1)
                    }
                }
                Node {
                    id: head
                    objectName: "Head"
                    position: Qt.vector3d(0, 0.1392, 0)
                    Node {
                        id: blink_L
                        objectName: "Blink.L"
                        position: Qt.vector3d(0.0319, 0.124874, 0.086304)
                    }
                    Node {
                        id: blink_R
                        objectName: "Blink.R"
                        position: Qt.vector3d(-0.0319, 0.124874, 0.086304)
                    }
                    Node {
                        id: ear_L
                        objectName: "Ear.L"
                        position: Qt.vector3d(0.042862, 0.16907, -0.00116)
                        rotation: Qt.quaternion(0.979413, -0.0389165, -0.140065, -0.140065)
                        scale: Qt.vector3d(1, 1, 1)
                        Node {
                            id: tip_L
                            objectName: "Tip.L"
                            position: Qt.vector3d(2.32831e-10, 0.0705519, 2.09548e-09)
                            rotation: Qt.quaternion(0.995095, 0.000173503, -0.0670936, -0.0726978)
                            scale: Qt.vector3d(1, 1, 1)
                        }
                    }
                    Node {
                        id: ear_R
                        objectName: "Ear.R"
                        position: Qt.vector3d(-0.05017, 0.161414, -0.00116)
                        rotation: Qt.quaternion(0.833291, -0.184245, 0.368565, 0.368565)
                        Node {
                            id: tip_R
                            objectName: "Tip.R"
                            position: Qt.vector3d(1.67638e-08, 0.0737705, -2.65427e-08)
                            rotation: Qt.quaternion(0.982791, 0.105588, -0.128133, -0.0809619)
                            scale: Qt.vector3d(1, 1, 1)
                        }
                    }
                }
            }
            Node {
                id: thigh_L
                objectName: "Thigh.L"
                position: Qt.vector3d(0.057188, 0.00110029, 0)
                rotation: Qt.quaternion(0.179677, 0.983726, 0, 0)
                Node {
                    id: shin_L
                    objectName: "Shin.L"
                    position: Qt.vector3d(-3.72529e-09, 0.0533229, 0)
                    rotation: Qt.quaternion(0.935432, 0.353506, 0, 0)
                    Node {
                        id: foot_L
                        objectName: "Foot.L"
                        position: Qt.vector3d(0, 0.053323, 1.86265e-09)
                        rotation: Qt.quaternion(-0.44662, 0.363408, -0.464843, 0.672596)
                        scale: Qt.vector3d(1, 1, 1)
                    }
                }
            }
            Node {
                id: thigh_R
                objectName: "Thigh.R"
                position: Qt.vector3d(-0.057188, 0.00110029, 0)
                rotation: Qt.quaternion(0.179677, 0.983726, 0, 0)
                Node {
                    id: shin_R
                    objectName: "Shin.R"
                    position: Qt.vector3d(3.72529e-09, 0.0533229, 0)
                    rotation: Qt.quaternion(0.935432, 0.353506, 0, 0)
                    Node {
                        id: foot_R
                        objectName: "Foot.R"
                        position: Qt.vector3d(0, 0.053323, 1.86265e-09)
                        rotation: Qt.quaternion(0.44662, -0.363408, -0.464843, 0.672596)
                        scale: Qt.vector3d(1, 1, 1)
                    }
                }
            }
        }
    }

}
